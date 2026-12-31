# Resolve Python export targets with uv, falling back to pip

A package can carry the Python wheels for several export targets, but pip evaluates environment markers against the machine it runs on. `pip download --platform win_amd64` on Linux omits a requirement marked `sys_platform == "win32"` without an error. We generate the lock file with `uv pip compile --universal`, choose each target's wheels from it with the `packaging` library, and leave pip to download the chosen wheels by exact version and hash.

`uv` is not guaranteed to be on a packaging machine. Without it, the export warns and resolves each target with pip. It then reads the metadata of the downloaded wheels, adds whatever pip omitted for that target and repeats until nothing is missing.

## Considered Options

- **Require uv**: simplest, but blocks exports on machines that cannot install it.
- **pip alone**: `pip lock` has no target options, and pip also demands packages the target does not need when their marker matches the packaging machine. Exporting `uvicorn[standard]` for Windows from Linux or macOS fails on `uvloop`, which has no Windows wheels.
- **pip with its marker environment overridden**: gives correct results, but relies on pip internals that can change in any release.

## Consequences

- An export through the pip fallback is complete or fails. It has no lock file.
- Neither installing a package nor packaging modules that all have a lock file needs `uv`.
- IPM bundles a `packaging` release that supports the oldest Python version IPM supports.
