"""Make the plugin's modules importable from the test files.

The plugin is loaded by Hermes from a file path, not from an installed package, so
its own directory is not on ``sys.path``. Tests import ``store`` and ``plugin_api``
directly; this puts that directory first.
"""

import sys
from pathlib import Path

PLUGIN_DIR = Path(__file__).resolve().parents[1]
if str(PLUGIN_DIR) not in sys.path:
    sys.path.insert(0, str(PLUGIN_DIR))
