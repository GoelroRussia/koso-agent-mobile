"""koso_remote_pc: gives the KOSO Agent app this computer's RustDesk ID.

The work is the dashboard router in ``dashboard/plugin_api.py``; no tools and no hooks.
"""


def register(ctx) -> None:  # noqa: ARG001 - the dashboard mounts the router
    return None
