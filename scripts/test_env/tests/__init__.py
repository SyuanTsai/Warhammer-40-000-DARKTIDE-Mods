"""Tests for the pinned test-environment preflight."""

import os
import sys
import tempfile
from pathlib import Path

if sys.platform == "win32":
    # A Windows 8.3 short TEMP (e.g. ABCDEF~1) makes resolved and unresolved paths
    # compare unequal. CI runners use long names, so normalize TEMP for local runs (SYP-871).
    _temp = str(Path(tempfile.gettempdir()).resolve())
    os.environ["TEMP"] = os.environ["TMP"] = _temp
    tempfile.tempdir = _temp
