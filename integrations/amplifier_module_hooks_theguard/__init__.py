"""The Amplifier hook module. Amplifier only loads a folder holding a package, so the hook lives here and the work stays in health.py,
which Claude Code, Codex and the Mac app run as a script. It is loaded by its own path under a private name, so nothing else called health is touched."""
import importlib.util
from pathlib import Path

__amplifier_module_type__ = "hook"

_file = Path(__file__).resolve().parent.parent / "health.py"
_spec = importlib.util.spec_from_file_location("theguard_health", _file)
health = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(health)


async def mount(coordinator, config=None):
    return await health.mount(coordinator, config)
