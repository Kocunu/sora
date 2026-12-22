"""Run from the checkout after building azahar_fuji_native with Ninja."""
import os
from pathlib import Path
import shlex
import subprocess
import sys
import shutil
import tempfile

rom = Path(sys.argv[1]).resolve(strict=True)
os.chdir("build")
commands = subprocess.check_output(["ninja", "-t", "commands", "azahar_fuji_native"], text=True)
link = shlex.split(commands.splitlines()[-1].split(" && ")[1])
link = [item for item in link if "libfuji_swift" not in item]
out = link.index("-o")
link[out-1:out+2] = ["-fobjc-arc", "-std=c++20", "-I../src/azahar_fuji_mac",
                     "../tools/sora/Smoke.mm", "-o", "SoraSmoke",
                     "-Wl,-rpath,@executable_path/bundle/SORA.app/Contents/Frameworks"]
subprocess.run(link, check=True, stdout=subprocess.DEVNULL)
with tempfile.TemporaryDirectory(prefix="sora-smoke-") as home:
    home = str(Path(home).resolve())
    Path(home, "Library/Application Support").mkdir(parents=True)
    env = dict(os.environ, HOME=home, CFFIXED_USER_HOME=home, SORA_TEST_HOME=home)
    def run():
        return subprocess.run(["./SoraSmoke", str(rom)], env=env, timeout=40, check=True)

    if env.get("SORA_BENCH_MATRIX"):
        renderer = env.get("SORA_RENDERER", "metal")
        if renderer not in ("metal", "vulkan"):
            raise ValueError("Select Metal or Vulkan")
        env.update(SORA_RENDERER=renderer, SORA_MULTIPLIER="0", SORA_BENCH_SCALE="1",
                   SORA_BENCH_PREPARE="1", SORA_BENCH_SAVE="1")
        env.pop("SORA_BENCH_LOAD", None)
        run()
        for key in ("SORA_BENCH_KEYS", "SORA_BENCH_PREPARE", "SORA_BENCH_SAVE"):
            env.pop(key, None)
        for scale in (1, 3, 6):
            with tempfile.TemporaryDirectory(prefix="sora-smoke-") as work:
                work = str(Path(work).resolve())
                shutil.copytree(home, work, dirs_exist_ok=True,
                                ignore=shutil.ignore_patterns("log", "Backups", "*.png"))
                sample = dict(env, HOME=work, CFFIXED_USER_HOME=work, SORA_TEST_HOME=work,
                              SORA_BENCH_LOAD="1", SORA_BENCH_SCALE=str(scale))
                result = subprocess.run(["./SoraSmoke", str(rom)], env=sample, timeout=40,
                                        check=True, text=True, stdout=subprocess.PIPE)
                rows = [list(map(float, line.split()[1:])) for line in result.stdout.splitlines()
                        if line.startswith("BENCH ")]
                if len(rows) != 5:
                    raise RuntimeError("Incomplete benchmark")
                def average(window):
                    seconds = sum(row[0] for row in window)
                    return [sum(row[i] * row[0] for row in window) / seconds for i in range(1, 5)]
                best = max((average(rows[i:i+3]) for i in range(3)), key=lambda x: x[0])
                print(f"{renderer} {scale}x  {best[0]:.1f}%  {best[1]:.1f} game FPS  "
                      f"{best[2]:.1f} submitted FPS  {best[3]:.1f}% process CPU", flush=True)
                if env.get("SORA_CAPTURE"):
                    target = Path("captures", "benchmark", renderer, str(scale))
                    target.mkdir(parents=True, exist_ok=True)
                    for name in ("before.png", "after.png"):
                        shutil.copyfile(Path(work, name), target / name)
        sys.exit(0)

    if env.get("SORA_STATE_TEST") == "restart":
        # Separate processes; introduce a marker only inside the disposable SD tree.
        env["SORA_STATE_TEST"] = "write"
        run()
        state, = Path(home, "states").glob("*.02.cst")
        title = state.name.split(".")[0].lower()
        sd = Path(home, "sdmc/Nintendo 3DS", "0" * 32, "0" * 32)
        data = sd / "title" / title[:8] / title[8:] / "data"
        data.mkdir(parents=True, exist_ok=True)
        marker = data / "sora-test.marker"
        marker.write_bytes(b"fixture")
        env["SORA_STATE_TEST"] = "read"
        env.pop("SORA_INPUT", None)
        result = run()
        assert state.with_name(title.upper() + ".11.cst").stat().st_size > 256
        copies = list(Path(home, "Backups", title.upper()).glob("*/data/sora-test.marker"))
        assert len(copies) == 1 and copies[0].read_bytes() == marker.read_bytes() == b"fixture"
        with state.open("r+b") as output:
            output.seek(-1, 2)
            last = output.read(1)[0]
            output.seek(-1, 2)
            output.write(bytes([last ^ 1]))
        env["SORA_STATE_TEST"] = "corrupt"
        run()
        assert len(list(Path(home, "Backups", title.upper()).glob("*/data/sora-test.marker"))) == 1
        print("Restart, permanent backup and corruption rejection passed")
    else:
        result = run()
    if "SORA_CAPTURE" in env and Path(home, "frame.png").is_file():
        capture = Path("captures")
        capture.mkdir(exist_ok=True)
        name = env.get("SORA_RENDERER", "software")
        if name in ("metal", "vulkan"):
            shutil.copyfile(Path(home, "frame.png"), capture / (name + ".png"))
    sys.exit(result.returncode)
