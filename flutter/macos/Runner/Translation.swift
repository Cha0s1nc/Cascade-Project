// Apple's on-device Translation framework for lyric translation, over the
// cascade/translation channel (lib/engine/translator.dart). A port of the
// desktop's helper (desktop/native/apple-translate/main.swift), in process
// instead of over stdin. Always into English.
//
//   supported() -> Bool               macOS 26+: TranslationSession without a view
//   availability([keys]) -> {key: "installed" | "supported" | "unsupported"}
//   translate(source, text) -> String  installed pairs only, which is all Dart asks
//   reset(source)                      forget a session that stopped answering
//   openSettings()                     Language & Region, to install a language
import Cocoa
import FlutterMacOS
import Translation

final class CascadeTranslation {
  private let channel: FlutterMethodChannel
  // One session per source language, kept so a model loads once per sheet
  // rather than once per line. TranslationSession is macOS 26+, so Any here.
  private var sessions: [String: Any] = [:]

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "cascade/translation", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "supported":
      if #available(macOS 26, *) { result(true) } else { result(false) }
    case "availability":
      let keys = args["languages"] as? [String] ?? []
      Task { result(await Self.availability(keys)) }
    case "translate":
      guard #available(macOS 26, *), let source = args["source"] as? String, let text = args["text"] as? String else {
        return result(FlutterError(code: "args", message: "translate needs macOS 26, source and text", details: nil))
      }
      Task { @MainActor in
        let session = sessions[source] as? TranslationSession
          ?? TranslationSession(installedSource: Locale.Language(identifier: source), target: Locale.Language(identifier: "en"))
        sessions[source] = session
        do {
          result(try await session.translate(text).targetText)
        } catch {
          // Start clean next time, e.g. after the language was removed from macOS.
          sessions[source] = nil
          result(FlutterError(code: "translate", message: String(describing: error), details: nil))
        }
      }
    case "reset":
      // A line got no answer in time: the next one starts a new session.
      if let source = args["source"] as? String { sessions[source] = nil }
      result(nil)
    case "openSettings":
      NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension")!)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func availability(_ keys: [String]) async -> [String: String] {
    let english = Locale.Language(identifier: "en"), availability = LanguageAvailability()
    var status: [String: String] = [:]
    for key in keys {
      switch await availability.status(from: Locale.Language(identifier: key), to: english) {
      case .installed: status[key] = "installed"
      case .supported: status[key] = "supported"
      default: status[key] = "unsupported"
      }
    }
    return status
  }
}
