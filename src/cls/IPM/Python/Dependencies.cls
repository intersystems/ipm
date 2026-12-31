/// Reads Python requirements, lock files and wheels, and decides which wheels an export target needs.
/// Nothing here uses the network or runs another program.
Class %IPM.Python.Dependencies Extends %RegisteredObject [ Abstract ]
{

/// Folder in a package that holds its exported wheels
Parameter WHEELSDIRECTORY = "python-wheels";

/// File in <parameter>WHEELSDIRECTORY</parameter> that lists the locked versions and hashes in a form every pip can read
Parameter LOCKEDREQUIREMENTS = "locked-requirements.txt";

/// The Python packages that <method>Execute</method> needs, as pip requirements. tomli is for Python 3.10 and earlier.
Parameter REQUIREDPACKAGES = """packaging>=26"" tomli";

/// Runs one operation and returns its result. Throws if Embedded Python is not available.
/// <ul>
/// <li>targets: {"versions": [], "platforms": []} to an array of export targets. An empty list means this instance's value.</li>
/// <li>check: {"modules", "targets", "workDir"} to {"errors": []}. Also writes constraints.txt for the modules without a lock file.</li>
/// <li>pins: {"lock", "out"} writes the versions in a lock file as pip constraints.</li>
/// <li>inputs: {"module", "out"} writes the module's requirements, and one for each declared wheel without ExtraPipFlags.</li>
/// <li>relocate: {"lock", "base", "module", "directory"} replaces the local files in a generated lock file with paths inside the package, and returns {wheel name: original path}. base is the folder uv wrote the lock file to and directory is where exported wheels go.</li>
/// <li>select: {"module", "targets", "workDir", "sources": {wheel name: path}} to {"gaps": [], "files": [], "copies": []}. Each entry of files lists wheels to download for one target.</li>
/// <li>unlocked: {"module", "targets", "dirs"} to {"errors": []} for what the locked packages and declared wheels need, but the lock file leaves out. dirs hold the locked wheels.</li>
/// <li>locked: {"module", "targets", "out"} writes <parameter>LOCKEDREQUIREMENTS</parameter>.</li>
/// <li>groups: {"modules"} to an array of arrays of modules that pip can resolve together. One whose requirements have hashes is on its own, and comes first.</li>
/// <li>requirements: {"modules", "target", "extra", "out", "constraints", "earlier", "constraintsOut"} writes the modules' requirements with markers resolved for one target, and the constraints together with the versions of the wheels in the earlier folders.</li>
/// <li>complete: {"modules", "target", "dir"} to {"missing": [], "wheels": {module name: []}} for the wheels pip downloaded. missing has what is absent or in the wrong version.</li>
/// <li>conflicts: {"packaged", "unpackaged", "targets", "dirs"} to {"warnings": []}.</li>
/// <li>options: {"file", "out"} to {"hasOptions": boolean}. Writes the lines of a requirements file that say where to find packages.</li>
/// <li>hashes: {"file"} to {"hasHashes": boolean} for a requirements file.</li>
/// <li>unfit: {"paths": []} to an array of the wheels that do not fit this instance although another wheel of the same Python package does.</li>
/// <li>covers: {"file"} to {"covers": boolean} for this instance and a <parameter>LOCKEDREQUIREMENTS</parameter> file.</li>
/// </ul>
/// A module is {"name", "root", "requirements", "lock", "wheels": [{"name", "path", "relative", "flags"}]}, where a missing file is "".
/// After relocate it also has "located", the result of that operation.
ClassMethod Execute(
	operation As %String,
	input As %DynamicAbstractObject) As %DynamicAbstractObject [ Internal ]
{
    do ..CheckEmbeddedPython()
    set output = ##class(%DynamicObject).%FromJSON(..ExecutePython(operation, input.%ToJSON()))
    if output.%IsDefined("missing") {
        set target = ##class(%File).NormalizeDirectory("python", $system.Util.ManagerDirectory())
        set message = "A Python package that IPM needs is missing or too old (" _ output.missing _ "). Run: python3 -m pip install --upgrade --target "
        $$$ThrowStatus($$$ERROR($$$GeneralError, message _ target _ " " _ ..#REQUIREDPACKAGES))
    }
    if output.%IsDefined("error") {
        $$$ThrowStatus($$$ERROR($$$GeneralError, output.error))
    }
    quit output.result
}

/// Throws if this instance does not have Embedded Python.
ClassMethod CheckEmbeddedPython() [ Internal ]
{
    if '$system.CLS.IsMthd("%SYS.Python", "Import") {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "Embedded Python is not available in this instance."))
    }
}

/// Describes a module's Python inputs in the form <method>Execute</method> takes.
/// A declared wheel whose file does not exist is left out.
ClassMethod Describe(module As %IPM.Storage.Module) As %DynamicObject [ Internal ]
{
    // NormalizeDirectory returns the current directory for ""
    set root = $select(module.Root = "": "", 1: ##class(%File).NormalizeDirectory(module.Root))
    set description = {"name": (module.Name), "root": (root), "requirements": "", "lock": "", "wheels": []}
    if root = "" {
        quit description
    }
    set requirements = ##class(%File).Construct(root, "requirements.txt")
    if ##class(%File).Exists(requirements) {
        set description.requirements = requirements
    }
    set lock = ##class(%File).Construct(root, "pylock.toml")
    if ##class(%File).Exists(lock) {
        set description.lock = lock
    }
    set orderedResourceList = module.GetOrderedResourceList()
    set key = ""
    for {
        #dim resource As %IPM.Storage.ResourceReference
        set resource = orderedResourceList.GetNext(.key)
        quit:key=""
        if ('$isobject(resource.Processor)) || ('resource.Processor.%IsA("%IPM.ResourceProcessor.PythonWheel")) || resource.IsTestScoped() {
            continue
        }
        set path = resource.Processor.GetWheelPath()
        if ##class(%File).Exists(path) {
            do description.wheels.%Push({"name": (resource.Name), "path": (path), "relative": (resource.Processor.GetRelativePath()), "flags": (resource.Processor.ExtraPipFlags)})
        }
    }
    quit description
}

/// Returns the folders that hold a module's declared and exported wheels, as pip --find-links arguments.
ClassMethod GetFindLinks(description As %DynamicObject) As %List [ Internal ]
{
    set args = ""
    set exported = ##class(%File).Construct(description.root, ..#WHEELSDIRECTORY)
    if (description.root '= "") && ##class(%File).DirectoryExists(exported) {
        set args = $listbuild("--find-links", exported)
    }
    set iterator = description.wheels.%GetIterator()
    while iterator.%GetNext(, .wheel) {
        // Without the last delimiter, which on Windows would escape a closing quote
        set directory = $extract(##class(%File).GetDirectory(wheel.path), 1, *-1)
        if '$data(seen(directory)) {
            set seen(directory) = ""
            set args = args _ $listbuild("--find-links", directory)
        }
    }
    quit args
}

/// Adds the files that a requirements file needs to found, subscripted by path relative to root: those it includes with
/// -r or -c, and wheels it gives as a path. Files outside root are left out with a warning.
ClassMethod GetIncludedFiles(
	root As %String,
	file As %String,
	ByRef found) [ Internal ]
{
    set path = ##class(%File).Construct(root, file)
    if '##class(%File).Exists(path) {
        quit
    }
    set stream = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(stream.LinkToFile(path))
    set includes = ##class(%Regex.Matcher).%New("\s*(?:-r|--requirement|-c|--constraint)[\s=]*([^\s=].*?)(?:\s+#.*)?\s*")
    set wheels = ##class(%Regex.Matcher).%New("\s*([^\s#-].*?\.whl)(?:\s*[\[;].*|\s+(?:--|#).*)?\s*")
    while 'stream.AtEnd {
        set line = stream.ReadLine(, .readStatus)
        $$$ThrowOnError(readStatus)
        set isInclude = includes.Match(line)
        if ('isInclude) && ('wheels.Match(line)) {
            continue
        }
        set value = $select(isInclude: includes.Group(1), 1: wheels.Group(1))
        if (value [ "://") || (value [ " @ ") {
            continue
        }
        // pip looks for an included file beside the file that names it, and for a wheel in the current folder
        set relative = ..GetPathInside($select(isInclude: $piece(file, "/", 1, *-1), 1: ""), $translate(value, "\""'", "/"))
        if relative = "" {
            do ##class(%IPM.General.LogManager).Warning(path _ " uses " _ value _ ", which is outside the module's folder and will be missing from this package")
        } elseif '$data(found(relative)) {
            set found(relative) = ""
            if isInclude {
                do ..GetIncludedFiles(root, relative, .found)
            }
        }
    }
}

/// Returns path, which is relative to folder, relative to the root that folder is in. Returns "" if it is outside that root.
/// <example>
/// // Returns "limits.txt"
/// write ##class(%IPM.Python.Dependencies).GetPathInside("sub", "../limits.txt")
/// </example>
ClassMethod GetPathInside(
	folder As %String,
	path As %String) As %String [ Internal ]
{
    if ($extract(path) = "/") || (path [ ":") {
        quit ""
    }
    set segments = $listfromstring(folder, "/")
    set isOutside = 0
    for i = 1:1:$length(path, "/") {
        set segment = $piece(path, "/", i)
        if segment = ".." {
            set isOutside = isOutside || ($listlength(segments) = 0)
            set segments = $select($listlength(segments) > 1: $list(segments, 1, *-1), 1: "")
        } elseif (segment '= "") && (segment '= ".") {
            set segments = segments _ $listbuild(segment)
        }
    }
    quit $select(isOutside: "", 1: $listtostring(segments, "/"))
}

/// Implements <method>Execute</method>. Takes and returns JSON: {"result"}, {"error"} for bad input or an unreadable file, or {"missing"} for a Python package.
ClassMethod ExecutePython(
	operation As %String,
	input As %String) As %String [ Internal, Language = python, Private ]
{
    import functools, glob, hashlib, json, os, re, sys, zipfile
    from email.parser import Parser
    from urllib.parse import unquote, urlparse
    from urllib.request import url2pathname
    try:
        from packaging import tags as tagging
        from packaging.markers import Marker, default_environment
        from packaging.requirements import InvalidRequirement, Requirement
        from packaging.specifiers import SpecifierSet
        from packaging.utils import canonicalize_name, parse_wheel_filename
    except ImportError as ex:
        return json.dumps({"missing": str(ex)})

    # The Linux names accept wheels for glibc 2.28 (RHEL 8) and earlier
    PLATFORM_NAMES = {
        "linux-x86_64": "manylinux_2_28_x86_64",
        "linux-arm64": "manylinux_2_28_aarch64",
        "windows-x86_64": "win_amd64",
        "macos-arm64": "macosx_14_0_arm64",
    }
    GLIBC_ALIASES = {"manylinux2014": 17, "manylinux2010": 12, "manylinux1": 5}
    HEADER = "# ipm: "
    # The options that say where to find packages
    SOURCE_OPTION = re.compile(r"(-i|-f|--index-url|--extra-index-url|--find-links|--trusted-host|--no-index)\b")

    def expand_platform(platform):
        """Returns every platform tag that installs on platform, best first, and its marker values."""
        tag = PLATFORM_NAMES.get(platform, platform)
        for alias, minor in GLIBC_ALIASES.items():
            if tag.startswith(alias + "_"):
                tag = "manylinux_2_%d_%s" % (minor, tag[len(alias) + 1:])
        match = re.fullmatch(r"(manylinux|musllinux)_(\d+)_(\d+)_(\w+)", tag)
        if match:
            family, major, minor, arch = match[1], int(match[2]), int(match[3]), match[4]
            lowest = 0 if family == "musllinux" else 5 if arch in ("x86_64", "i686") else 17
            found = []
            for m in range(minor, lowest - 1, -1):
                found.append("%s_%d_%d_%s" % (family, major, m, arch))
                if family == "manylinux":
                    found += ["%s_%s" % (a, arch) for a, n in GLIBC_ALIASES.items() if n == m]
            env = dict(sys_platform="linux", platform_system="Linux", os_name="posix", platform_machine=arch)
            return found + ["linux_" + arch], env
        match = re.fullmatch(r"macosx_(\d+)_(\d+)_(arm64|x86_64)", tag)
        if match:
            env = dict(sys_platform="darwin", platform_system="Darwin", os_name="posix", platform_machine=match[3])
            return list(tagging.mac_platforms((int(match[1]), int(match[2])), match[3])), env
        machine = {"win_amd64": "AMD64", "win_arm64": "ARM64", "win32": "x86"}.get(tag)
        if machine:
            return [tag], dict(sys_platform="win32", platform_system="Windows", os_name="nt", platform_machine=machine)
        raise ValueError("Unknown Python platform '%s'. Use one of %s, or a wheel platform tag such as manylinux_2_34_x86_64."
                         % (platform, ", ".join(PLATFORM_NAMES)))

    def make_targets(versions, platforms):
        here = "%d.%d" % sys.version_info[:2]
        for version in versions:
            if not re.fullmatch(r"3\.\d+", version):
                raise ValueError("Invalid Python version '%s'. Use <major>.<minor>, such as 3.12." % version)
        result = []
        for version in versions or [here]:
            for platform in platforms or [""]:
                if platform:
                    platform_tags, env = expand_platform(platform)
                else:
                    platform_tags, env = list(dict.fromkeys(t.platform for t in tagging.sys_tags() if t.platform != "any")), {}
                native = not versions and not platforms
                # The patch release a target runs is unknown, so markers are tested against both ends of the range.
                full = [default_environment()["python_full_version"]] if native else [version + ".0", version + ".99"]
                result.append({
                    "label": "Python %s on %s" % (version, platform or "this platform"),
                    "version": full[0] if native else version, "native": native,
                    "platforms": platform_tags, "env": env, "full": full,
                })
        return result

    def environments(target):
        version = ".".join(target["version"].split(".")[:2])
        for full in target["full"]:
            env = dict(default_environment(), **target["env"])
            if target["env"]:
                env.update(platform_release="", platform_version="")
            env.update(python_version=version, python_full_version=full, implementation_version=full)
            yield env

    def applies(marker, target, extras=("",)):
        return marker is None or any(marker.evaluate(dict(env, extra=e)) for env in environments(target) for e in extras)

    def lock_applies(marker, target, lock):
        groups = {"extras": set(), "dependency_groups": set(lock.default_groups or [])}
        return marker is None or any(marker.evaluate(dict(env, **groups), context="lock_file") for env in environments(target))

    def wheel_tags(target):
        major, minor = map(int, target["version"].split(".")[:2])
        interpreter = "cp%d%d" % (major, minor)
        found = list(tagging.cpython_tags((major, minor), abis=[interpreter], platforms=target["platforms"]))
        found += tagging.compatible_tags((major, minor), interpreter=interpreter, platforms=target["platforms"])
        return {tag: rank for rank, tag in reversed(list(enumerate(found)))}

    def file_name(wheel):
        return getattr(wheel, "name", None) or unquote(os.path.basename(wheel.path or urlparse(wheel.url).path))

    def wheels_of(package):
        """The package's wheels, including one that requirements.txt gives as a URL"""
        found = list(package.wheels or [])
        if package.archive and file_name(package.archive).endswith(".whl"):
            found.append(package.archive)
        return found

    def wheel_info(path):
        name, version, _, tag_set = parse_wheel_filename(os.path.basename(path)[:-4] + ".whl")
        return name, version, tag_set

    def fits(path, tags):
        return any(tag in tags for tag in wheel_info(path)[2])

    def sha256(path):
        with open(path, "rb") as f:
            return hashlib.sha256(f.read()).hexdigest()

    @functools.lru_cache(maxsize=None)
    def read_metadata(path):
        """The wheel's package name and the requirements in its metadata"""
        try:
            with zipfile.ZipFile(path) as archive:
                found = [n for n in archive.namelist() if re.fullmatch(r"[^/]+\.dist-info/METADATA", n)]
                if not found:
                    raise ValueError("it has no METADATA file")
                headers = Parser().parsestr(archive.read(found[0]).decode("utf-8"), headersonly=True)
            if not headers["Name"]:
                raise ValueError("its METADATA has no Name")
            return canonicalize_name(headers["Name"]), [Requirement(r) for r in headers.get_all("Requires-Dist") or []]
        except Exception as ex:
            raise ValueError("Cannot read the wheel %s: %s" % (path, ex))

    def wheel_files(folder):
        return sorted(glob.glob(os.path.join(glob.escape(folder), "*.whl")))

    def rank(name, ranks):
        return min((ranks[t] for t in parse_wheel_filename(name)[3] if t in ranks), default=None)

    def read_lock(module):
        # Imported here because installing never reads a lock file, and an older packaging has no pylock
        try:
            import tomllib
        except ImportError:
            import tomli as tomllib
        from packaging.pylock import Pylock
        path = module["lock"]
        try:
            with open(path, "rb") as f:
                return Pylock.from_dict(tomllib.load(f))
        except Exception as ex:
            raise ValueError("Cannot read %s: %s" % (path, ex))

    def anchor(line, folder, root):
        """Makes a relative path in line absolute, because the line gets copied to a file in another folder."""
        option = re.match(r"(-c|--constraint|-f|--find-links)[\s=]*(.+)", line)
        if line.startswith("-") and not option:
            return line
        value = option[2].strip("'\"") if option else re.split(r"\s*(?:\[|;|\s--)", line)[0]
        # pip looks for a constraints file beside the file that names it, and for a wheel in the current folder
        for base in ([folder, root] if option else [root]):
            path = os.path.abspath(os.path.join(base, value))
            if os.path.exists(path):
                if not option:
                    return path + line[len(value):]
                path = path.replace("\\", "/")
                return "%s %s" % (option[1], '"%s"' % path if " " in path else path)
        return line

    def read_requirements(path, root=None):
        """Yields each line of a requirements file and the files it includes, with its parsed requirement or None.
        A file included by URL is not read, so its line is yielded instead."""
        folder = os.path.dirname(path)
        root = root or folder
        with open(path, encoding="utf-8-sig") as f:
            text = re.sub(r"\\\r?\n", " ", f.read())
        for line in text.splitlines():
            line = re.sub(r"(^|\s)#.*$", "", line).strip()
            include = re.match(r"(?:-r|--requirement)[\s=]*(.+)", line)
            if include and "://" in include[1]:
                yield line, None
            elif include:
                yield from read_requirements(os.path.join(folder, include[1].strip().strip("'\"")), root)
            elif line:
                requirement = None
                if not line.startswith("-"):
                    try:
                        requirement = Requirement(re.split(r"\s--", line)[0].strip())
                    except InvalidRequirement:
                        pass
                yield line if requirement else anchor(line, folder, root), requirement

    def direct_requirements(module, target):
        if module["requirements"]:
            for _, requirement in read_requirements(module["requirements"]):
                if requirement and applies(requirement.marker, target):
                    yield requirement

    def direct_constraints(module, target):
        if module["requirements"]:
            for line, _ in read_requirements(module["requirements"]):
                option = re.match(r"(?:-c|--constraint)[\s=]*(.+)", line)
                if option and "://" not in line:
                    for _, constraint in read_requirements(option[1].strip().strip("'\"")):
                        if constraint and applies(constraint.marker, target):
                            yield constraint

    def has_hashes(path):
        return any("--hash" in line for line, _ in read_requirements(path))

    def bare(requirement):
        """The requirement as text without its marker"""
        copy = Requirement(str(requirement))
        copy.marker = None
        return str(copy)

    def covers(requires_python, environment_markers, envs):
        envs = list(envs)
        if requires_python and not any(SpecifierSet(str(requires_python)).contains(e["python_full_version"], prereleases=True) for e in envs):
            return False
        return not environment_markers or any(Marker(str(m)).evaluate(e) for m in environment_markers for e in envs)

    def locked_versions(lock, target):
        found = {}
        for package in lock.packages:
            if lock_applies(package.marker, target, lock):
                found.setdefault(canonicalize_name(package.name), set()).add(package.version)
        return found

    def show(versions):
        return " and ".join(sorted(str(v) for v in versions)) or "no version"

    def write_lines(path, lines):
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            f.writelines(line + "\n" for line in lines)

    def pins(lock):
        for package in lock.packages:
            if package.version is not None and not uses_groups(package.marker):
                yield "%s==%s%s" % (package.name, package.version, " ; %s" % package.marker if package.marker else "")

    def uses_groups(marker):
        return marker is not None and re.search(r"\b(extras|dependency_groups)\b", str(marker)) is not None

    def pip_marker(package, lock, targets):
        """The package's marker for a requirements file, which cannot test extras or dependency groups"""
        if not uses_groups(package.marker):
            return " ; %s" % package.marker if package.marker else ""
        clauses = []
        for target in targets:
            if lock_applies(package.marker, target, lock):
                env = next(environments(target))
                clauses.append("(%s)" % " and ".join('%s == "%s"' % (k, env[k]) for k in ("python_version", "sys_platform", "platform_machine")))
        return " ; " + " or ".join(dict.fromkeys(clauses)) if clauses else None

    def check(modules, targets, workDir):
        errors, constraints = [], []
        for target in targets:
            ranks = wheel_tags(target)
            seen = {}
            for module in modules:
                name = module["name"]
                found = {}
                if module["lock"]:
                    lock = read_lock(module)
                    if not covers(lock.requires_python, lock.environments, environments(target)):
                        errors.append("The pylock.toml of %s does not cover %s." % (name, target["label"]))
                        continue
                    found = locked_versions(lock, target)
                    for requirement in direct_requirements(module, target):
                        versions = found.get(canonicalize_name(requirement.name), set())
                        if not requirement.url and not any(v is None or requirement.specifier.contains(v, prereleases=True) for v in versions):
                            errors.append("The pylock.toml of %s is out of date: requirements.txt asks for %s, but it locks %s." % (name, bare(requirement), show(versions)))
                    for constraint in direct_constraints(module, target):
                        versions = found.get(canonicalize_name(constraint.name), set())
                        if any(v is not None and not constraint.specifier.contains(v, prereleases=True) for v in versions):
                            errors.append("The pylock.toml of %s is out of date: a constraints file asks for %s, but it locks %s." % (name, bare(constraint), show(versions)))
                # A module can declare one wheel of a package for each platform
                fitting = {wheel_info(w["path"])[0] for w in module["wheels"] if fits(w["path"], ranks)}
                for wheel in module["wheels"]:
                    package, version, _ = wheel_info(wheel["path"])
                    if package not in fitting:
                        errors.append("The wheel %s of %s does not support %s. Declare one that does, or remove its <PythonWheel> from module.xml if an earlier export added it." % (os.path.basename(wheel["path"]), name, target["label"]))
                    elif not fits(wheel["path"], ranks):
                        continue
                    found.setdefault(package, set()).add(version)
                    if len(found[package]) > 1:
                        errors.append("%s declares the wheel %s, but needs %s %s." % (name, os.path.basename(wheel["path"]), package, show(found[package] - {version})))
                for package, versions in found.items():
                    other, others = seen.setdefault(package, (name, versions))
                    if other != name and not (versions & others):
                        errors.append("%s needs %s %s, but %s needs %s." % (name, package, show(versions), other, show(others)))
        for module in modules:
            if module["lock"] and not errors:
                constraints += pins(read_lock(module))
            constraints += ["%s==%s" % wheel_info(w["path"])[:2] for w in module["wheels"]]
        write_lines(os.path.join(workDir, "constraints.txt"), dict.fromkeys(constraints))
        return {"errors": list(dict.fromkeys(errors))}

    def relocate(lock, base, module, directory):
        own = {os.path.basename(w["path"]): w["relative"] for w in module["wheels"]}
        located = {}
        def replace(match):
            value = json.loads(match[2])
            path = url2pathname(urlparse(value).path) if match[1] == "url" else os.path.normpath(os.path.join(base, value))
            name = os.path.basename(path)
            located[name] = path
            return "path = " + json.dumps(own.get(name, directory + "/" + name))
        with open(lock, encoding="utf-8") as f:
            text = f.read()
        write_lines(lock, re.sub(r'\b(url)\s*=\s*("file:[^"]+")|\b(path)\s*=\s*("[^"]+")', lambda m: replace((m[0], m[1] or m[3], m[2] or m[4])), text).splitlines())
        return located

    def source_options(path):
        return [line for line, _ in read_requirements(path) if SOURCE_OPTION.match(line)]

    def select(module, targets, workDir, sources):
        lock = read_lock(module)
        options = source_options(module["requirements"]) if module["requirements"] else []
        gaps, files, copies, done = [], [], [], set()
        for number, target in enumerate(targets):
            ranks, lines = wheel_tags(target), []
            for package in lock.packages:
                if not lock_applies(package.marker, target, lock):
                    continue
                ranked = [(rank(file_name(w), ranks), i, w) for i, w in enumerate(wheels_of(package))]
                ranked = [r for r in ranked if r[0] is not None]
                if not ranked:
                    gaps.append("%s %s has no wheel for %s (needed by %s)" % (package.name, package.version or "", target["label"], module["name"]))
                    continue
                wheel = min(ranked)[2]
                name = file_name(wheel)
                if name in done:
                    continue
                done.add(name)
                path = sources.get(name)
                if wheel.path and not path:
                    path = module.get("located", {}).get(name) or os.path.normpath(os.path.join(os.path.dirname(module["lock"]), wheel.path))
                if path:
                    if not os.path.exists(path):
                        raise ValueError("%s asks for %s, which does not exist." % (module["lock"], path))
                    expected = {w.hashes["sha256"] for w in wheels_of(package) if file_name(w) == name and "sha256" in w.hashes}
                    if expected and sha256(path) not in expected:
                        raise ValueError("The wheel %s does not have the hash that the pylock.toml of %s gives for it." % (path, module["name"]))
                    copies.append(path)
                else:
                    digest = wheel.hashes.get("sha256")
                    if not digest:
                        raise ValueError("%s has no sha256 hash for %s." % (module["lock"], name))
                    source = " @ " + wheel.url if wheel is package.archive else "==%s" % package.version
                    lines.append("%s%s --hash=sha256:%s" % (package.name, source, digest))
            if lines:
                path = os.path.join(workDir, "download-%s-%d.txt" % (module["name"], number))
                write_lines(path, options + lines)
                files.append({"path": path, "target": number})
        return {"gaps": gaps, "files": files, "copies": copies}

    def locked(module, targets, out):
        lock = read_lock(module)
        header = {"requires-python": str(lock.requires_python or ""), "environments": [str(m) for m in lock.environments or []]}
        # select has already compared the wheels that the lock file names with its hashes
        declared = {}
        for wheel in module["wheels"]:
            declared.setdefault(wheel_info(wheel["path"])[:2], []).append(sha256(wheel["path"]))
        lines = [HEADER + json.dumps(header)]
        for package in lock.packages:
            marker = pip_marker(package, lock, targets)
            wheels = wheels_of(package)
            if marker is None or not wheels:
                continue
            version = package.version or wheel_info(file_name(wheels[0]))[1]
            hashes = [w.hashes["sha256"] for w in wheels if "sha256" in w.hashes]
            hashes += declared.get((canonicalize_name(package.name), version), [])
            lines.append("%s==%s%s%s" % (package.name, version, marker, "".join(" --hash=sha256:" + h for h in dict.fromkeys(hashes))))
        write_lines(out, lines)
        return {}

    def unlocked(module, targets, dirs):
        """pip rejects a locked package that needs something the lock file does not have in a matching version."""
        errors, lock = [], read_lock(module)
        declared = [w["path"] for w in module["wheels"] if not w["flags"]]
        paths = declared + [p for d in dirs for p in wheel_files(d)]
        for target in targets:
            ranks, versions, own, wheels = wheel_tags(target), locked_versions(lock, target), {}, {}
            for path in paths:
                name, version, _ = wheel_info(path)
                if not fits(path, ranks):
                    continue
                if path in declared:
                    own[name] = {version}
                elif not {version, None} & versions.get(name, set()):
                    continue
                wheels.setdefault(name, path)
            todo, seen = [(name, "") for name in wheels], set()
            todo += [(canonicalize_name(r.name), extra) for r in direct_requirements(module, target) for extra in r.extras]
            while todo:
                item = todo.pop()
                name, extra = item
                if item in seen or name not in wheels:
                    continue
                seen.add(item)
                for need in read_metadata(wheels[name])[1]:
                    if not applies(need.marker, target, (extra,)):
                        continue
                    other = canonicalize_name(need.name)
                    todo += [(other, e) for e in need.extras]
                    # The install command puts declared wheels that are not locked in their own pip call.
                    found = versions.get(other, set()) | (set() if name in versions else own.get(other, set()))
                    if not any(v is None or need.specifier.contains(v, prereleases=True) for v in found):
                        errors.append("The pylock.toml of %s is incomplete or out of date: %s needs %s for %s, but it locks %s." % (
                            module["name"], "%s[%s]" % (name, extra) if extra else name, bare(need), target["label"], show(found)))
        return {"errors": list(dict.fromkeys(errors))}

    def groups(modules):
        hashed = [m for m in modules if m["requirements"] and has_hashes(m["requirements"])]
        rest = [m for m in modules if m not in hashed]
        return [[m] for m in hashed] + ([rest] if rest else [])

    def requirements(modules, target, extra, out, constraints=None, earlier=(), constraintsOut=None):
        lines, ranks = [], wheel_tags(target)
        for module in modules:
            if module["requirements"]:
                for line, requirement in read_requirements(module["requirements"]):
                    if requirement is None:
                        if re.match(r"-r|--requirement", line) and not target["native"]:
                            raise ValueError("The requirements.txt of %s includes a URL (%s). Exporting it for another Python version or platform needs uv." % (module["name"], line))
                        lines.append(line)
                    elif applies(requirement.marker, target):
                        hashes = re.search(r"\s--.*$", line)
                        lines.append(bare(requirement) + (hashes[0] if hashes else ""))
        wheels = [w["path"] for m in modules for w in m["wheels"] if not w["flags"] and fits(w["path"], ranks)]
        # pip in hash-checking mode rejects a requirement without a hash
        if any("--hash" in line for line in lines):
            if extra:
                raise ValueError("The requirements.txt of %s has hashes, but leaves out %s." % (modules[0]["name"], " and ".join(extra)))
            wheels = ["%s --hash=sha256:%s" % (w, sha256(w)) for w in wheels]
        write_lines(out, dict.fromkeys(lines + wheels + extra))
        if constraintsOut:
            with open(constraints, encoding="utf-8") as f:
                pinned = f.read().splitlines()
            pinned += ["%s==%s" % wheel_info(p)[:2] for d in earlier for p in wheel_files(d)]
            write_lines(constraintsOut, dict.fromkeys(pinned))
        return {}

    def complete(modules, target, dir):
        have = {}
        for path in wheel_files(dir):
            name, needs = read_metadata(path)
            have[name] = (os.path.basename(path), needs, wheel_info(path)[1])
        missing, wheels = {}, {}
        for module in modules:
            todo = [(canonicalize_name(r.name), frozenset(r.extras)) for r in direct_requirements(module, target)]
            todo += [(wheel_info(w["path"])[0], frozenset()) for w in module["wheels"] if not w["flags"]]
            # A path or URL has no name to follow, so a module that uses one gets everything.
            if module["requirements"] and any(r is None and re.match(r"[^-]|-r|--requirement", line) for line, r in read_requirements(module["requirements"])):
                todo += [(name, frozenset()) for name in have]
            seen = set()
            while todo:
                item = todo.pop()
                if item in seen or item[0] not in have:
                    continue
                seen.add(item)
                for need in have[item[0]][1]:
                    if applies(need.marker, target, item[1] or ("",)):
                        name = canonicalize_name(need.name)
                        if name not in have or not need.specifier.contains(have[name][2], prereleases=True):
                            missing[bare(need)] = 1
                        if name in have:
                            todo.append((name, frozenset(need.extras)))
            wheels[module["name"]] = sorted({have[name][0] for name, _ in seen})
        return {"missing": list(missing), "wheels": wheels}

    def conflicts(packaged, unpackaged, targets, dirs):
        shipped = {}
        paths = [p for d in dirs for p in wheel_files(d)] + [w["path"] for m in packaged for w in m["wheels"]]
        for path in paths:
            name, version, _ = wheel_info(path)
            shipped.setdefault(name, set()).add(version)
        warnings = []
        def compare(module, name, text, matches):
            if name in shipped and not any(matches(v) for v in shipped[name]):
                warnings.append("%s, which is not in this package, needs %s, but the package contains %s %s." % (module["name"], text, name, show(shipped[name])))
        for module in unpackaged:
            for wheel in module["wheels"]:
                name, version, _ = wheel_info(wheel["path"])
                compare(module, name, "%s==%s" % (name, version), lambda v: v == version)
            for target in targets:
                if module["lock"]:
                    for name, versions in locked_versions(read_lock(module), target).items():
                        compare(module, name, "%s==%s" % (name, show(versions)), lambda v: v in versions)
                else:
                    for requirement in direct_requirements(module, target):
                        if not requirement.url:
                            compare(module, canonicalize_name(requirement.name), bare(requirement), lambda v: requirement.specifier.contains(v, prereleases=True))
        return {"warnings": list(dict.fromkeys(warnings))}

    def file_covers(file):
        with open(file, encoding="utf-8") as f:
            first = f.readline()
        header = json.loads(first[len(HEADER):]) if first.startswith(HEADER) else {}
        return {"covers": covers(header.get("requires-python"), header.get("environments"), [default_environment()])}

    def unfit(paths):
        tags = set(tagging.sys_tags())
        fitting = {wheel_info(p)[0] for p in paths if fits(p, tags)}
        return [p for p in paths if wheel_info(p)[0] in fitting and not fits(p, tags)]

    def file_hashes(file):
        return {"hasHashes": has_hashes(file)}

    def write_options(file, out):
        lines = source_options(file)
        write_lines(out, lines)
        return {"hasOptions": bool(lines)}

    def write_pins(lock, out):
        write_lines(out, pins(read_lock({"lock": lock})))
        return {}

    def inputs(module, out):
        lines = [line for line, _ in read_requirements(module["requirements"])] if module["requirements"] else []
        lines += ["%s==%s" % wheel_info(w["path"])[:2] for w in module["wheels"] if not w["flags"]]
        write_lines(out, dict.fromkeys(lines))
        return {}

    operations = {
        "inputs": inputs, "targets": make_targets, "check": check, "pins": write_pins, "relocate": relocate, "select": select, "locked": locked,
        "requirements": requirements, "complete": complete, "conflicts": conflicts, "covers": file_covers, "options": write_options,
        "unlocked": unlocked, "groups": groups, "hashes": file_hashes, "unfit": unfit,
    }
    try:
        return json.dumps({"result": operations[operation](**json.loads(input))})
    except ImportError as ex:
        return json.dumps({"missing": str(ex)})
    except (OSError, ValueError) as ex:
        return json.dumps({"error": str(ex)})
}

}
