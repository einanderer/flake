"""strata-prepare: make a Qwen4-35B-A3B .strata tier ready for Strata's main engine and write its run config.

--config names a run config in strata-q4-lite form (args: --model TIER.strata --ple-gguf TABLE --max-ctx N --kv F).
Strata's own setup code converts the tier (dense GGUF, engine pack, expert profile, draft layer) into --converted;
what is made already is skipped, a tier file that changed is converted again. The run config written to --out starts
the engine at --exe; the config key "extra_args" is appended to the engine's arguments (a flag given there replaces
the one Strata chose).
"""
import argparse
import json
import sys
from pathlib import Path

ap = argparse.ArgumentParser()
ap.add_argument("--terminal", required=True, help="Strata's terminal/ directory")
ap.add_argument("--exe", required=True, help="the main engine")
ap.add_argument("--config", required=True)
ap.add_argument("--converted", required=True, help="folder the conversion is written to")
ap.add_argument("--tokenizer", required=True, help="folder with the model's Hugging Face tokenizer files")
ap.add_argument("--out", required=True)
a = ap.parse_args()

sys.path.insert(0, a.terminal)
import setup  # noqa: E402
from strata_control import qwen4_family  # noqa: E402

cfg = json.loads(Path(a.config).read_text())
extra = [str(x) for x in cfg.pop("extra_args", [])]
tok = {name: Path(a.tokenizer) / name for name in qwen4_family.TOKENIZER_FILES}
out = setup.qwen4_main_prepare_if_needed(cfg, models_folder=Path(a.converted), tok=tok, env={qwen4_family.QWEN4_ON_MAIN_ENV: "1"})
if not qwen4_family.is_main_converted_config(out):
    sys.exit("strata-prepare: the model could not be prepared for the main engine")

args = list(out["args"])
i = 0
while i < len(extra):
    flag = extra[i]
    value = extra[i + 1] if i + 1 < len(extra) and not extra[i + 1].startswith("--") else None
    if flag in args:
        if value is not None:
            args[args.index(flag) + 1] = value
    else:
        args += [flag] if value is None else [flag, value]
    i += 1 if value is None else 2
out.update(exe=a.exe, args=args)
Path(a.out).write_text(json.dumps(out, indent=1))
