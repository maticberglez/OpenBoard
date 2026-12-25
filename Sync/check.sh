#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
out=.build/sync
mkdir -p "$out"
cp Sources/OpenBoardCoreFFI/include/OpenBoardCoreFFI.h "$out"/
echo 'module OpenBoardCoreFFI { header "OpenBoardCoreFFI.h" export * }' > "$out/module.modulemap"
xcrun swiftc -D SYNC_TEST -I "$out" Sources/OpenBoardCore/OpenBoardCore.swift Sources/OpenBoard/BoardSync.swift Sync/Check.swift core/target/release/libopenboard_core.a -liconv -lsqlite3 -o "$out/check"
python3 -B - "${1:-}" <<'PY'
import os, shutil, socket, time, signal, sqlite3, base64, json, secrets, subprocess, sys, tempfile, threading, uuid
from pathlib import Path
sys.path.insert(0, "Sync")
from relay import ThreadingHTTPServer, Relay, DB
exe = str(Path(".build/sync/check").resolve())
worker = Path("Sync/openboard-preview").resolve() if sys.argv[1] == "--worker" else None
source = Path(sys.argv[1]).resolve() if sys.argv[1] and not worker else None
with tempfile.TemporaryDirectory(dir="/tmp") as work:
    os.chdir(work)
    if source:
        if not source.is_relative_to(Path("/tmp").resolve()):
            raise ValueError("Only a preview copy in /tmp is allowed")
        with sqlite3.connect(source.as_uri()+"?mode=ro",uri=True) as original, sqlite3.connect("a.sqlite") as db:
            original.backup(db)
    token=secrets.token_urlsafe(32)
    if worker:
        for name in ("package.json", "cloudflare.config.ts", "vite.config.ts", "tsconfig.json"):
            shutil.copy(worker/name, work)
        shutil.copytree(worker/"src", "src")
        os.symlink(worker/"node_modules", "node_modules")
        Path(".dev.vars").write_text("TOKEN="+token+"\n")
        with socket.socket() as sock:
            sock.bind(("127.0.0.1",0))
            port=sock.getsockname()[1]
        proc=subprocess.Popen(["node_modules/.bin/vp","dev","--host","127.0.0.1","--port",str(port),"--strictPort"],start_new_session=True)
        try:
            for _ in range(120):
                if proc.poll() is not None: raise RuntimeError("Local Worker failed to start")
                try:
                    socket.create_connection(("127.0.0.1",port),timeout=.2).close()
                    break
                except OSError: time.sleep(.25)
            profile=dict(endpoint=f"http://127.0.0.1:{port}/v2/board",token=token,
                         key=base64.b64encode(secrets.token_bytes(32)).decode(),workspace=str(uuid.uuid4()))
            os.environ["OPENBOARD_PREVIEW"]=base64.b64encode(json.dumps(profile).encode()).decode()
            subprocess.run([exe,work],check=True)
        finally:
            if proc.poll() is None: os.killpg(proc.pid,signal.SIGTERM)
            proc.wait(timeout=10)
        sys.exit(0)
    with sqlite3.connect(DB) as db:
        db.execute("CREATE TABLE versions(id INTEGER PRIMARY KEY, tag TEXT, body BLOB)")
    server=ThreadingHTTPServer(("127.0.0.1",0),Relay)
    server.authorization=b"Bearer "+token.encode()
    threading.Thread(target=server.serve_forever,daemon=True).start()
    profile=dict(endpoint=f"http://127.0.0.1:{server.server_port}/v2/board",token=token,
                 key=base64.b64encode(secrets.token_bytes(32)).decode(),workspace=str(uuid.uuid4()))
    os.environ["OPENBOARD_PREVIEW"]=base64.b64encode(json.dumps(profile).encode()).decode()
    subprocess.run([exe,work],check=True)
    print("Revision sizes", [r[0] for r in db.execute("SELECT length(body) FROM versions ORDER BY id")])
    print("Encrypted first version, bytes:",db.execute("SELECT length(body) FROM versions ORDER BY id LIMIT 1").fetchone()[0])
    server.shutdown()
PY
