# InterSystems Package Manager

The language of building, distributing and installing IPM packages.

## Python dependencies

**Export target**:
A Python version and platform pair that a package's Python dependencies are exported for.
_Avoid_: Environment, architecture

**Platform**:
The operating system and CPU half of an export target, such as Linux on x86-64.
_Avoid_: OS, architecture

**Exported wheel**:
A wheel IPM adds to a package because the module's Python requirements call for it.
_Avoid_: Bundled wheel, downloaded wheel

**Declared wheel**:
A wheel the module's author names as a resource in the module manifest.
_Avoid_: Explicit wheel, wheel resource

**Lock file**:
The exact record of the Python packages, versions and hashes a module needs across its export targets.
_Avoid_: Pinned requirements, freeze file
