from pathlib import Path
import subprocess, tempfile, json
import sys

root = Path(sys.argv[1]).resolve()
run = (root / "iniciar").read_text()
outer = run.split("guard=('")[1].split("'")[0]
with tempfile.TemporaryDirectory(prefix="voz-", dir="/private/tmp") as tm:
    probe = Path(tm) / "prueba"
    subprocess.run(["/usr/bin/clang", "tests/aislamiento.c", "-o", probe], check=True)

    def test(profile, args):
        return subprocess.check_output(
            [
                "/usr/bin/sandbox-exec",
                "-D",
                "ROOT=" + str(root),
                "-D",
                "PY=" + str(args[0]),
                "-p",
                profile,
                *args,
            ],
            env={
                "VOZ_WAV": "control.wav",
                "HOME": tm,
                "TMPDIR": tm,
                "PATH": "/usr/bin:/bin",
                "LANG": "en_US.UTF-8",
            },
            text=True,
            timeout=25,
        )

    assert test(outer, [probe]).strip() == "ok"
    print("verificador OK")
    for mode in ([], ["--texto"], ["--wav"], ["--vivo"]):
        out = test(outer, [root / "env/bin/python", root / "runner.py", *mode])
        policy = out.split("\n", 1)[1]
        files = [root / "sellar.py", root / "manifest.json", root / "runner.py"]
        if mode and mode != ["--vivo"]:
            files.extend(
                [root / "app/voice/lola.safetensors", root / "app/voice/model.safetensors"]
            )
        if mode == ["--texto"]:
            files.append(root / "app/small/model.bin")
        assert all(p.is_file() for p in files)
        # Only the probe executable is substituted. Keep network and data rules as generated.
        policy = policy.replace(
            "(literal " + json.dumps(str(root / "env/bin/python")) + ")",
            "(literal " + json.dumps(str(probe)) + ")",
        )
        assert test(policy, [probe, *files]).strip() == "ok"
        print(mode or "voz", "OK")
