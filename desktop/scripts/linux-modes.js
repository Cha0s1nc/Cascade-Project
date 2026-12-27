// Give the Linux build sane file modes before it's packed.
//
// Why this exists: on CI, Electron's own files (the cascade binary, the .so
// libraries, the .pak files and locales/) come out of electron-builder's
// unpack as 0666 and 0777. The deb and rpm keep those modes, so every user
// on the machine could replace /opt/Cascade/cascade or libffmpeg.so and run
// code as whoever opens Cascade next. 2.4.1 shipped this way.
//
// So normalise everything under appOutDir: directories and anything with an
// exec bit get 0755, everything else 0644. Symlinks are left alone (their
// mode means nothing). chrome-sandbox gets 0755 here too; the deb/rpm
// after-install script then makes it setuid root where user namespaces
// aren't available, same as before.

const fs = require('fs')
const path = require('path')

function normalise(dir) {
  let changed = 0
  for (const ent of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, ent.name)
    if (ent.isSymbolicLink()) continue
    const mode = fs.statSync(p).mode & 0o7777
    let want
    if (ent.isDirectory()) {
      want = 0o755
      changed += normalise(p)
    } else {
      want = mode & 0o111 ? 0o755 : 0o644
    }
    if (mode !== want) {
      fs.chmodSync(p, want)
      changed++
    }
  }
  return changed
}

// Throws if anything under dir is still writable by group or others, so a
// bad mode fails the build instead of shipping.
function assertNoSharedWrite(dir) {
  const bad = []
  const walk = (d) => {
    for (const ent of fs.readdirSync(d, { withFileTypes: true })) {
      const p = path.join(d, ent.name)
      if (ent.isSymbolicLink()) continue
      if (fs.statSync(p).mode & 0o022) bad.push(p)
      if (ent.isDirectory()) walk(p)
    }
  }
  walk(dir)
  if (bad.length) throw new Error(`group/world-writable files left in ${dir}:\n${bad.join('\n')}`)
}

module.exports = { normalise, assertNoSharedWrite }
