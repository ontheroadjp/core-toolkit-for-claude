import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
# The pytest entry point needs the repository root for scripts.* imports (#822).
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))
if str(REPO_ROOT / "scripts") not in sys.path:
    sys.path.insert(0, str(REPO_ROOT / "scripts"))
