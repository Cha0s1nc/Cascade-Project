// electron-builder afterPack: per-platform fixes before the installers are made.
const path = require('path')
const adhocSign = require('./adhoc-sign').default
const { normalise, assertNoSharedWrite } = require('./linux-modes')

exports.default = async function afterPack(context) {
  if (context.electronPlatformName === 'linux') {
    const n = normalise(context.appOutDir)
    assertNoSharedWrite(context.appOutDir)
    console.log(`  • linux file modes normalised (${n} changed) in ${path.basename(context.appOutDir)}`)
    return
  }
  await adhocSign(context)
}
