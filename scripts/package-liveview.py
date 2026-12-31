"""Build and smoke-test the two Live View FunctionGraph archives outside the worktree."""

import hashlib
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


ROOT = Path(__file__).resolve().parents[1]
CLOUD = ROOT / "cloud" / "liveview"
# https://support.huaweicloud.com/devg-functiongraph/functiongraph_02_0611.html
BOOTSTRAP = b"/opt/function/runtime/nodejs20.15/rtsp/nodejs/bin/node $RUNTIME_CODE_ROOT/index.js\n"
DISPATCH = "hita-liveview-dispatch.zip"
TIMER = "hita-liveview-timer.zip"


def run(args, cwd, env):
    subprocess.run(args, cwd=cwd, env=env, check=True, timeout=240)


def add(archive, name, content, mode=0o644):
    info = ZipInfo(name, (1980, 1, 1, 0, 0, 0))
    info.create_system = 3
    info.external_attr = (stat.S_IFREG | mode) << 16
    archive.writestr(info, content, compress_type=ZIP_DEFLATED, compresslevel=9)


def build(temp, npm, env):
    stage = temp / "timer"
    stage.mkdir()
    sources = ("index.js", "package.json", "package-lock.json")
    for name in sources:
        shutil.copyfile(CLOUD / "timer" / name, stage / name)
    run([npm, "ci", "--omit=dev", "--ignore-scripts", "--no-audit", "--no-fund"], stage, env)

    with ZipFile(temp / DISPATCH, "w") as archive:
        add(archive, "bootstrap", BOOTSTRAP, 0o755)
        add(archive, "index.js", (CLOUD / "index.js").read_bytes())
    with ZipFile(temp / TIMER, "w") as archive:
        for name in sources:
            add(archive, name, (stage / name).read_bytes())
        for path in sorted((stage / "node_modules").rglob("*")):
            relative = path.relative_to(stage)
            if ".bin" in relative.parts or path.name == ".package-lock.json":
                continue
            if path.is_symlink():
                raise ValueError(f"unexpected dependency symlink: {relative}")
            if not path.is_file():
                continue
            if path.name.startswith((".env", ".npmrc")) or path.suffix.lower() in (".key", ".p12", ".pem"):
                raise ValueError(f"unexpected dependency file: {relative}")
            add(archive, relative.as_posix(), path.read_bytes())


# Exercise the extracted handlers without binding a socket or accessing a cloud service.
SMOKE = r"""
const assert = require('node:assert/strict');
const { Readable } = require('node:stream');
const https = require('node:https');
const http = require('node:http');
global.fetch = http.request = https.request = () => assert.fail('unexpected network access');
async function main() {
  const app = require('./index.js');
  if (process.argv[1] === 'timer') {
    assert.equal(typeof require('esdk-obs-nodejs'), 'function');
    await assert.rejects(app.handler({ trigger_type: 'invalid' }, {}), /timer event required/);
    assert.equal((await app.sync({ httpMethod: 'GET' }, {})).statusCode, 405);
    return;
  }
  const env = { LIVE_DISPATCH_SECRET: 'fixture'.repeat(6) };
  const context = { getUserData: name => env[name] };
  const event = { httpMethod: 'POST', path: '/dispatch', headers: {},
    isBase64Encoded: true, body: Buffer.from('{}').toString('base64') };
  assert.equal((await app.dispatch(event, context)).statusCode, 403);
  event.headers.authorization = 'Bearer ' + env.LIVE_DISPATCH_SECRET;
  const reply = await app.dispatch(event, context);
  assert.equal(reply.statusCode, 400);
  assert.equal(JSON.parse(reply.body).code, 'invalid_job');
  const handle = app.server(env).listeners('request')[0];
  for (const [method, url, headers, expected] of [
    ['GET', '/health', {}, 200], ['POST', '/dispatch', {}, 403], ['POST', '/dispatch', event.headers, 400]
  ]) {
    const request = Object.assign(Readable.from([Buffer.from('{}')]), { method, url, headers });
    let status;
    await handle(request, { writeHead: code => { status = code }, end: body => JSON.parse(body) });
    assert.equal(status, expected);
  }
}
main().catch(error => { console.error(error); process.exitCode = 1; });
"""

STARTUP = r"""
const assert = require('node:assert/strict');
const http = require('node:http');
let started = false;
http.Server.prototype.listen = function(port, host) {
  assert.equal(port, 8000);
  assert.equal(host, '127.0.0.1');
  started = true;
  return this;
};
process.on('exit', () => assert.ok(started, 'HTTP function did not start'));
"""


def verify(temp, node, env):
    for filename, role in ((DISPATCH, "dispatch"), (TIMER, "timer")):
        staging = temp / ("check-" + role)
        with ZipFile(temp / filename) as archive:
            if archive.testzip() is not None:
                raise RuntimeError(f"corrupt archive: {filename}")
            if filename == DISPATCH:
                if set(archive.namelist()) != {"bootstrap", "index.js"} or archive.read("bootstrap") != BOOTSTRAP:
                    raise RuntimeError("unexpected HTTP package contents")
                if stat.S_IMODE(archive.getinfo("bootstrap").external_attr >> 16) != 0o755:
                    raise RuntimeError("bootstrap must be executable")
            archive.extractall(staging)
        run([node, "--check", "index.js"], staging, env)
        run([node, "-e", SMOKE, role], staging, env)
        if filename == DISPATCH:
            (staging / "startup-check.cjs").write_text(STARTUP, encoding="utf-8")
            run([node, "-r", "./startup-check.cjs", "index.js"], staging, env)


def main():
    npm = shutil.which("npm.cmd" if os.name == "nt" else "npm")
    node = shutil.which("node")
    if not npm or not node:
        raise SystemExit("node and npm are required")
    env = {name: os.environ[name] for name in ("PATH", "HOME", "TEMP", "TMP", "SYSTEMROOT", "WINDIR",
           "COMSPEC", "PATHEXT", "USERPROFILE", "APPDATA", "LOCALAPPDATA") if name in os.environ}
    with tempfile.TemporaryDirectory(prefix="hita-liveview-") as directory:
        temp = Path(directory)
        env["npm_config_userconfig"] = str(temp / ".npmrc")
        build(temp, npm, env)
        verify(temp, node, env)
        for filename in (DISPATCH, TIMER):
            target = CLOUD / filename
            output = tempfile.NamedTemporaryFile(dir=CLOUD, suffix=".zip", delete=False)
            staged = Path(output.name)
            try:
                with output, (temp / filename).open("rb") as source:
                    shutil.copyfileobj(source, output)
                staged.replace(target)
            finally:
                staged.unlink(missing_ok=True)
            data = target.read_bytes()
            print(f"{filename}  {len(data)} bytes  SHA256 {hashlib.sha256(data).hexdigest()}")


if __name__ == "__main__":
    main()
