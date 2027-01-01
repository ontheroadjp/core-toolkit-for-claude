"""Installed host entry point. Never import modules from the caller's project."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from scripts.quality_benchmark.history import main

if __name__ == "__main__":
    try:
        main()
    except Exception:
        sys.exit("Implementation history unavailable. Do not replay this run.")
