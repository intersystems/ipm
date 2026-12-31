Include %IPM.Common

/// Tests how export targets, lock files and requirements are read. Uses files in a temporary folder and no network.
Class Test.PM.Unit.PythonDependencies Extends %UnitTest.TestCase
{

Property Directory As %String(MAXLEN = "");

Method OnBeforeOneTest(testName As %String) As %Status
{
    set ..Directory = ##class(%IPM.Utils.File).CreateTempDirectory()
    quit $$$OK
}

Method OnAfterOneTest(testName As %String) As %Status
{
    quit ##class(%IPM.Utils.File).RemoveDirectoryTree(..Directory)
}

/// Writes lines to a file in the test's folder and returns its path.
Method WriteFile(
	name As %String,
	lines... As %String) As %String
{
    set path = ..Directory _ name
    set stream = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(stream.LinkToFile(path))
    for i = 1:1:lines {
        $$$ThrowOnError(stream.WriteLine(lines(i)))
    }
    $$$ThrowOnError(stream.%Save())
    quit path
}

/// Runs an operation of the class under test.
ClassMethod Execute(
	operation As %String,
	input As %DynamicObject) As %DynamicAbstractObject
{
    quit ##class(%IPM.Python.Dependencies).Execute(operation, input)
}

/// Returns the export targets for every combination of versions and platforms.
ClassMethod GetTargets(
	versions As %DynamicArray,
	platforms As %DynamicArray) As %DynamicArray
{
    quit ..Execute("targets", {"versions": (versions), "platforms": (platforms)})
}

/// Returns a module's description without declared wheels.
ClassMethod GetModule(
	requirements As %String = "",
	lock As %String = "") As %DynamicObject
{
    quit {"name": "app", "root": "", "requirements": (requirements), "lock": (lock), "wheels": []}
}

/// Writes a lock file with a compiled package, a Windows-only package and a package without wheels for Python 3.14.
Method WriteLock(environments As %String = "") As %String
{
    set url = "https://example.invalid/"
    set hash = ", hashes = { sha256 = ""00"" } },"
    quit ..WriteFile("pylock.toml", "lock-version = ""1.0""", "created-by = ""test""", "requires-python = "">=3.10""", environments,
        "[[packages]]", "name = ""native""", "version = ""2.0""", "wheels = [",
        "{ url = """ _ url _ "native-2.0-cp310-cp310-manylinux_2_17_x86_64.whl""" _ hash,
        "{ url = """ _ url _ "native-2.0-cp310-cp310-manylinux_2_28_x86_64.whl""" _ hash,
        "{ url = """ _ url _ "native-2.0-cp310-cp310-win_amd64.whl""" _ hash, "]",
        "[[packages]]", "name = ""windows-only""", "version = ""1.0""", "marker = ""sys_platform == 'win32'""", "wheels = [",
        "{ url = """ _ url _ "windows_only-1.0-py3-none-any.whl""" _ hash, "]")
}

Method TestTargets()
{
    set targets = ..GetTargets(["3.10", "3.12"], ["linux-x86_64", "windows-x86_64"])
    do $$$AssertEquals(targets.%Size(), 4, "Every version is combined with every platform")
    set linux = targets.%Get(0)
    do $$$AssertEquals(linux.label, "Python 3.10 on linux-x86_64")
    do $$$AssertEquals(linux.platforms.%Get(0), "manylinux_2_28_x86_64", "The Linux names start from glibc 2.28")
    do $$$AssertTrue(linux.platforms.%ToJSON() [ """manylinux2014_x86_64""", "Older wheels are accepted under their older names")
    do $$$AssertEquals(targets.%Get(1).platforms.%ToJSON(), "[""win_amd64""]")

    set targets = ..GetTargets([], ["manylinux_2_34_aarch64"])
    do $$$AssertEquals(targets.%Get(0).platforms.%Get(0), "manylinux_2_34_aarch64", "A wheel platform tag is accepted")
    do $$$AssertEquals(targets.%Get(0).env."platform_machine", "aarch64")

    set targets = ..GetTargets([], [])
    do $$$AssertEquals(targets.%Size(), 1)
    do $$$AssertTrue(targets.%Get(0).native, "Defaults to this instance")
}

Method TestInvalidTargets()
{
    do ..AssertThrows("targets", {"versions": [], "platforms": ["linux"]}, "Unknown Python platform 'linux'")
    do ..AssertThrows("targets", {"versions": ["312"], "platforms": []}, "Invalid Python version '312'")
}

/// Asserts that an operation throws an error containing expected.
Method AssertThrows(
	operation As %String,
	input As %DynamicObject,
	expected As %String)
{
    try {
        do ..Execute(operation, input)
        do $$$AssertFailure("Expected an error containing: " _ expected)
    } catch ex {
        do $$$AssertTrue(ex.DisplayString() [ expected, "Error contains: " _ expected)
    }
}

Method TestSelectWheels()
{
    set module = ..GetModule(, ..WriteLock())
    set targets = ..GetTargets(["3.10"], ["linux-x86_64", "windows-x86_64"])
    set result = ..Execute("select", {"module": (module), "targets": (targets), "workDir": (..Directory), "sources": {}})
    do $$$AssertEquals(result.gaps.%Size(), 0)
    do $$$AssertEquals(result.files.%Size(), 2, "Each target has wheels to download")
    do $$$AssertTrue(..ReadFile(result.files.%Get(1).path) [ "windows-only==1.0 --hash=sha256:00", "A marker is tested against the target, not this machine")
    do $$$AssertNotTrue(..ReadFile(result.files.%Get(0).path) [ "windows-only")

    set targets = ..GetTargets(["3.10", "3.14"], ["linux-x86_64", "windows-x86_64", "macos-arm64"])
    set result = ..Execute("select", {"module": (module), "targets": (targets), "workDir": (..Directory), "sources": {}})
    do $$$AssertEquals(result.gaps.%Size(), 4, "Every missing wheel is listed")
    do $$$AssertEquals(result.gaps.%Get(0), "native 2.0 has no wheel for Python 3.10 on macos-arm64 (needed by app)")
}

/// Returns the contents of a small text file.
ClassMethod ReadFile(path As %String) As %String
{
    set stream = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(stream.LinkToFile(path))
    set text = stream.Read(, .sc)
    $$$ThrowOnError(sc)
    quit text
}

Method TestLockCoverage()
{
    set module = ..GetModule(, ..WriteLock("environments = [""sys_platform == 'win32'""]"))
    set targets = ..GetTargets(["3.9", "3.10"], ["linux-x86_64", "windows-x86_64"])
    set errors = ..Execute("check", {"modules": [(module)], "targets": (targets), "workDir": (..Directory)}).errors
    do $$$AssertEquals(errors.%Size(), 3, "Only Python 3.10 on Windows is covered")
    do $$$AssertEquals(errors.%Get(0), "The pylock.toml of app does not cover Python 3.9 on linux-x86_64.")
}

Method TestOutdatedLock()
{
    set requirements = ..WriteFile("requirements.txt", "# a comment", "-r more.txt", "windows-only>1; sys_platform == 'win32'")
    do ..WriteFile("more.txt", "native>=2,\", "  <3", "extra-package; sys_platform == 'darwin'")
    set module = ..GetModule(requirements, ..WriteLock())
    set targets = ..GetTargets(["3.10"], ["linux-x86_64"])
    set input = {"modules": [(module)], "targets": (targets), "workDir": (..Directory)}
    do $$$AssertEquals(..Execute("check", input).errors.%ToJSON(), "[]", "A requirement for another platform does not count")

    set input.targets = ..GetTargets(["3.10"], ["windows-x86_64"])
    set errors = ..Execute("check", input).errors
    do $$$AssertEquals(errors.%Size(), 1)
    do $$$AssertTrue(errors.%Get(0) [ "asks for windows-only>1, but it locks 1.0")
}

/// Requirements are copied to a file in another folder, so the relative paths in them become absolute.
Method TestRelativePaths()
{
    do ..WriteFile("limits.txt", "six<1.17")
    do ..WriteFile("local-1.0-py3-none-any.whl", "")
    set requirements = ..WriteFile("requirements.txt", "-c limits.txt", "--find-links=.", "--extra-index-url https://example.invalid/simple", "./local-1.0-py3-none-any.whl", "six")
    set out = ..Directory _ "out.txt"
    set input = {"modules": [(..GetModule(requirements))], "target": (..GetTargets([], []).%Get(0)), "extra": [], "out": (out)}
    do ..Execute("requirements", input)
    set text = ..ReadFile(out)
    do $$$AssertTrue(text [ ("-c " _ $translate(..Directory, "\", "/") _ "limits.txt"), "The constraints file has a full path")
    do $$$AssertNotTrue(text [ "--find-links=.", "The wheel folder has a full path")
    do $$$AssertTrue(text [ (..Directory _ "local-1.0-py3-none-any.whl"), "The wheel has a full path")
    do $$$AssertTrue(text [ "--extra-index-url https://example.invalid/simple", "A URL is unchanged")

    do $$$AssertTrue(..Execute("options", {"file": (requirements), "out": (out)}).hasOptions)
    set text = ..ReadFile(out)
    do $$$AssertTrue((text [ "--extra-index-url") && (text [ "--find-links") && (text '[ "six") && (text '[ "limits"), "Only the options that say where to find packages are kept")
}

/// The files that requirements.txt includes are found, except those outside the module's folder.
Method TestIncludedFiles()
{
    $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(..Directory _ "sub"))
    do ..WriteFile("requirements.txt", "-r sub/more.txt  # comment", "--constraint=limits.txt", "-r ../outside.txt", "-r https://example.invalid/r.txt", "six",
        "./vendor/a-1.0-py3-none-any.whl ; python_version > '3'", "b @ https://example.invalid/b-1.0-py3-none-any.whl", "../c-1.0-py3-none-any.whl")
    do ..WriteFile("sub/more.txt", "-c ../limits.txt", "-r ./deep.txt", "-r more.txt")
    do ..WriteFile("sub/deep.txt", "lune")
    do ##class(%IPM.Python.Dependencies).GetIncludedFiles(..Directory, "requirements.txt", .found)
    set list = ""
    set file = $order(found(""))
    while file '= "" {
        set list = list _ $listbuild(file)
        set file = $order(found(file))
    }
    do $$$AssertEquals($listtostring(list), "limits.txt,sub/deep.txt,sub/more.txt,vendor/a-1.0-py3-none-any.whl")
}

/// A lock file gives a requirement on a URL as an archive instead of as wheels.
Method TestWheelFromUrl()
{
    set url = "https://example.invalid/direct-1.0-py3-none-any.whl"
    set lock = ..WriteFile("pylock.toml", "lock-version = ""1.0""", "created-by = ""test""", "[[packages]]", "name = ""direct""", "archive = { url = """ _ url _ """, hashes = { sha256 = ""00"" } }")
    set module = ..GetModule(, lock)
    set targets = ..GetTargets(["3.12"], ["windows-x86_64"])
    set result = ..Execute("select", {"module": (module), "targets": (targets), "workDir": (..Directory), "sources": {}})
    do $$$AssertEquals(result.gaps.%Size(), 0)
    do $$$AssertTrue(..ReadFile(result.files.%Get(0).path) [ ("direct @ " _ url _ " --hash=sha256:00"), "Downloaded from its URL")
    set out = ..Directory _ "locked-requirements.txt"
    do ..Execute("locked", {"module": (module), "targets": (targets), "out": (out)})
    do $$$AssertTrue(..ReadFile(out) [ "direct==1.0 --hash=sha256:00", "Installed by version")
}

/// Returns a module's description with declared wheels.
ClassMethod GetModuleWithWheels(paths... As %String) As %DynamicObject
{
    set module = ..GetModule()
    for i = 1:1:paths {
        do module.wheels.%Push({"path": (paths(i)), "relative": ("wheels/" _ ##class(%File).GetFilename(paths(i))), "flags": ""})
    }
    quit module
}

/// A version that only the target rules out counts as missing.
Method TestVersionForTarget()
{
    do ##class(%IPM.Test.Utils).WriteWheel(..Directory, "app_a-1.0-py3-none-any.whl", "app-b<2; sys_platform == 'win32'|app-b")
    do ##class(%IPM.Test.Utils).WriteWheel(..Directory, "app_b-2.0-py3-none-any.whl")
    set module = ..GetModule(..WriteFile("requirements.txt", "app-a"))
    set targets = ..GetTargets(["3.12"], ["windows-x86_64", "linux-x86_64"])
    set result = ..Execute("complete", {"modules": [(module)], "target": (targets.%Get(0)), "dir": (..Directory)})
    do $$$AssertEquals(result.missing.%ToJSON(), "[""app-b<2""]", "Windows needs an older version")
    set result = ..Execute("complete", {"modules": [(module)], "target": (targets.%Get(1)), "dir": (..Directory)})
    do $$$AssertEquals(result.missing.%ToJSON(), "[]")
    do $$$AssertEquals(result.wheels.app.%Size(), 2)
}

/// A module can declare a wheel for each platform, but every target needs one that fits.
Method TestWheelPerPlatform()
{
    set windows = ##class(%IPM.Test.Utils).WriteWheel(..Directory, "plat-1.0-py3-none-win_amd64.whl")
    set linux = ##class(%IPM.Test.Utils).WriteWheel(..Directory, "plat-1.0-py3-none-manylinux_2_17_x86_64.whl")
    set input = {"modules": [(..GetModuleWithWheels(windows, linux))], "workDir": (..Directory)}
    set input.targets = ..GetTargets(["3.12"], ["windows-x86_64", "linux-x86_64"])
    do $$$AssertEquals(..Execute("check", input).errors.%ToJSON(), "[]")

    set out = ..Directory _ "out.txt"
    do ..Execute("requirements", {"modules": (input.modules), "target": (input.targets.%Get(0)), "extra": [], "out": (out)})
    set text = ..ReadFile(out)
    do $$$AssertTrue((text [ "win_amd64") && (text '[ "manylinux"), "Only the wheel for the target is used")

    set input.targets = ..GetTargets(["3.12"], ["macos-arm64"])
    set errors = ..Execute("check", input).errors
    do $$$AssertEquals(errors.%Size(), 2)
    do $$$AssertTrue(errors.%Get(0) [ "does not support Python 3.12 on macos-arm64")

    set any = ##class(%IPM.Test.Utils).WriteWheel(..Directory, "plat-1.0-py3-none-any.whl")
    set unfit = ##class(%IPM.Test.Utils).WriteWheel(..Directory, "plat-1.0-py3-none-win32.whl")
    do $$$AssertEquals(..Execute("unfit", {"paths": [(unfit), (any)]}).%Size(), $select($$$isWINDOWS: 0, 1: 1), "Another wheel fits this instance")
    do $$$AssertEquals(..Execute("unfit", {"paths": [(unfit)]}).%Size(), 0, "The only wheel is never skipped")
}

/// pip applies hash checking to every requirement in a call, so a module with hashes is resolved on its own.
Method TestHashedRequirements()
{
    set wheel = ##class(%IPM.Test.Utils).WriteWheel(..Directory, "local-1.0-py3-none-any.whl")
    set hashed = ..GetModuleWithWheels(wheel)
    set hashed.requirements = ..WriteFile("hashed.txt", "six==1.17.0 \", "  --hash=sha256:00")
    set plain = ..GetModule(..WriteFile("plain.txt", "lune"))
    set groups = ..Execute("groups", {"modules": [(plain), (hashed)]})
    do $$$AssertEquals(groups.%Size(), 2)
    do $$$AssertEquals(groups.%Get(0).%Get(0).requirements, hashed.requirements, "The versions of a module with hashes are settled first")

    set out = ..Directory _ "out.txt"
    set input = {"modules": [(hashed)], "target": (..GetTargets([], []).%Get(0)), "extra": [], "out": (out)}
    do ..Execute("requirements", input)
    do $$$AssertTrue(..ReadFile(out) [ (wheel _ " --hash=sha256:"), "The declared wheel gets a hash too")
    set input.extra = ["lune"]
    do ..AssertThrows("requirements", input, "has hashes, but leaves out lune")

    set constraints = ..WriteFile("constraints.txt", "colorama==0.4.6")
    set constraintsOut = ..Directory _ "constraints-out.txt"
    set input = {"modules": [(plain)], "target": (input.target), "extra": [], "out": (out), "constraints": (constraints), "earlier": [(..Directory)], "constraintsOut": (constraintsOut)}
    do ..Execute("requirements", input)
    set text = ..ReadFile(constraintsOut)
    do $$$AssertTrue((text [ "colorama==0.4.6") && (text [ "local==1.0"), "The other modules are held to the same versions")
}

/// A requirements file included by URL is left to pip, which can only read it for this machine.
Method TestRequirementsUrl()
{
    set line = "-r https://example.invalid/r.txt"
    set module = ..GetModule(..WriteFile("requirements.txt", line))
    set out = ..Directory _ "out.txt"
    set input = {"modules": [(module)], "target": (..GetTargets([], []).%Get(0)), "extra": [], "out": (out)}
    do ..Execute("requirements", input)
    do $$$AssertTrue(..ReadFile(out) [ line)
    set input.target = ..GetTargets([], ["windows-x86_64"]).%Get(0)
    do ..AssertThrows("requirements", input, "needs uv")
}

/// A wheel that is copied into the package must have the hash that the lock file gives.
Method TestWrongHash()
{
    set wheel = ##class(%IPM.Test.Utils).WriteWheel(..Directory _ "wheels", "local-1.0-py3-none-any.whl")
    set lock = ..WriteFile("pylock.toml", "lock-version = ""1.0""", "created-by = ""test""", "[[packages]]", "name = ""local""", "version = ""1.0""",
        "wheels = [{ path = ""wheels/local-1.0-py3-none-any.whl"", hashes = { sha256 = ""00"" } }]")
    set input = {"module": (..GetModule(, lock)), "targets": (..GetTargets([], [])), "workDir": (..Directory), "sources": {}}
    do ..AssertThrows("select", input, "does not have the hash")
    do input.sources.%Set("local-1.0-py3-none-any.whl", wheel)
    do ..AssertThrows("select", input, "does not have the hash")
}

/// A lock file is out of date if it breaks a constraint or leaves out what a requested extra needs.
Method TestLockConstraintsAndExtras()
{
    do ..WriteFile("limits.txt", "app-b<2")
    set requirements = ..WriteFile("requirements.txt", "app-a[more]", "-c limits.txt")
    set lock = ..WriteFile("pylock.toml", "lock-version = ""1.0""", "created-by = ""test""",
        "[[packages]]", "name = ""app-a""", "version = ""1.0""", "wheels = [{ url = ""https://example.invalid/app_a-1.0-py3-none-any.whl"", hashes = { sha256 = ""00"" } }]", "[[packages]]", "name = ""app-b""", "version = ""2.0""", "wheels = [{ url = ""https://example.invalid/app_b-2.0-py3-none-any.whl"", hashes = { sha256 = ""00"" } }]")
    set module = ..GetModule(requirements, lock)
    set targets = ..GetTargets(["3.12"], ["linux-x86_64"])
    set errors = ..Execute("check", {"modules": [(module)], "targets": (targets), "workDir": (..Directory)}).errors
    do $$$AssertEquals(errors.%Size(), 1)
    do $$$AssertTrue(errors.%Get(0) [ "a constraints file asks for app-b<2, but it locks 2.0")

    do ##class(%IPM.Test.Utils).WriteWheel(..Directory, "app_a-1.0-py3-none-any.whl", "app-a[all]; extra == 'more'|app-b; extra == 'all'|app-c; extra == 'all'|app-d; extra == 'other'")
    set errors = ..Execute("unlocked", {"module": (module), "targets": (targets), "dirs": [(..Directory)]}).errors
    do $$$AssertEquals(errors.%Size(), 1, "Only what the requested extra needs")
    do $$$AssertTrue(errors.%Get(0) [ "app-a[all] needs app-c for Python 3.12 on linux-x86_64, but it locks no version")
}

/// A lock file must have everything that its packages need on each target, in a version they accept.
Method TestIncompleteLock()
{
    set lock = ..WriteFile("pylock.toml", "lock-version = ""1.0""", "created-by = ""test""",
        "[[packages]]", "name = ""app-a""", "version = ""1.0""", "wheels = [{ url = ""https://example.invalid/app_a-1.0-py3-none-any.whl"", hashes = { sha256 = ""00"" } }]", "[[packages]]", "name = ""app-b""", "version = ""2.0""", "wheels = [{ url = ""https://example.invalid/app_b-2.0-py3-none-any.whl"", hashes = { sha256 = ""00"" } }]")
    set module = ..GetModule(..WriteFile("requirements.txt", "app-a"), lock)
    set locked = ..Directory _ "locked"
    do ##class(%IPM.Test.Utils).WriteWheel(locked, "app_a-1.0-py3-none-any.whl", "app-b")
    do ##class(%IPM.Test.Utils).WriteWheel(locked, "app_b-2.0-py3-none-any.whl", "app-a>=2|app-c|app-d; sys_platform == 'win32'")
    set input = {"module": (module), "targets": (..GetTargets(["3.12"], ["linux-x86_64"])), "dirs": [(locked)]}
    set errors = ..Execute("unlocked", input).errors
    do $$$AssertEquals(errors.%Size(), 2, "What only Windows needs is not missing on Linux")
    do $$$AssertTrue(errors.%Get(0) [ "app-b needs app-a>=2 for Python 3.12 on linux-x86_64, but it locks 1.0")
    do $$$AssertTrue(errors.%Get(1) [ "app-b needs app-c for Python 3.12 on linux-x86_64, but it locks no version")

    set input.targets = ..GetTargets(["3.12"], ["windows-x86_64"])
    do $$$AssertEquals(..Execute("unlocked", input).errors.%Size(), 3, "Windows also needs app-d")

    // Declared wheels install separately, so they can need each other. A locked package cannot need one.
    do ##class(%IPM.Test.Utils).WriteWheel(locked, "app_b-2.0-py3-none-any.whl", "")
    for name = "own_a", "own_b" {
        set path = ##class(%IPM.Test.Utils).WriteWheel(..Directory _ "declared", name _ "-1.0-py3-none-any.whl", $select(name = "own_a": "own-b|app-a", 1: ""))
        do module.wheels.%Push({"name": (name), "path": (path), "relative": (name), "flags": ""})
    }
    do $$$AssertEquals(..Execute("unlocked", input).errors.%Size(), 0)
    do ##class(%IPM.Test.Utils).WriteWheel(locked, "app_b-2.0-py3-none-any.whl", "own-b")
    do $$$AssertTrue(..Execute("unlocked", input).errors.%Get(0) [ "app-b needs own-b")
}

/// The error for a damaged wheel names it.
Method TestUnreadableWheel()
{
    do ..WriteFile("broken-1.0-py3-none-any.whl", "not a zip file")
    set input = {"modules": [], "target": (..GetTargets([], []).%Get(0)), "dir": (..Directory)}
    do ..AssertThrows("complete", input, "broken-1.0-py3-none-any.whl")
}

/// The generated lock file has no paths of the machine it was made on.
Method TestRelocate()
{
    set lock = ..WriteFile("pylock.toml", "archive = { path = ""../vendor/a-1.0-py3-none-any.whl"" }", "{ url = ""file:///somewhere/b-1.0-py3-none-any.whl"" }", "{ url = ""https://example.invalid/c.whl"" }")
    set located = ..Execute("relocate", {"lock": (lock), "base": (..Directory _ "sub"), "module": (..GetModule()), "directory": "python-wheels"})
    set text = ..ReadFile(lock)
    do $$$AssertTrue((text [ "path = ""python-wheels/a-1.0-py3-none-any.whl""") && (text [ "path = ""python-wheels/b-1.0-py3-none-any.whl""") && (text [ "https://example.invalid/c.whl"))
    do $$$AssertEquals(located.%Get("a-1.0-py3-none-any.whl"), ##class(%File).Construct(..Directory, "vendor", "a-1.0-py3-none-any.whl"))
}

Method TestLockedRequirements()
{
    set module = ..GetModule(, ..WriteLock())
    set out = ..Directory _ "locked-requirements.txt"
    do ..Execute("locked", {"module": (module), "targets": (..GetTargets([], [])), "out": (out)})
    do $$$AssertTrue(..ReadFile(out) [ "windows-only==1.0 ; sys_platform == ""win32"" --hash=sha256:00", "Markers and hashes are kept")

    set old = ..WriteFile("old.txt", "# ipm: {""requires-python"": ""<3"", ""environments"": []}")
    do $$$AssertNotTrue(..Execute("covers", {"file": (old)}).covers, "Another Python version is not covered")
    set new = ..WriteFile("new.txt", "# ipm: {""requires-python"": "">=3"", ""environments"": []}")
    do $$$AssertTrue(..Execute("covers", {"file": (new)}).covers)
}

Method TestFlagsNamingTargets()
{
    set params("PythonVersions") = "3.12"
    do ##class(%IPM.Python.Exporter).ResolveParameters(.params, 0)
    do $$$AssertEquals(params("ExportPythonDependencies"), 1, "Naming a target turns the export on")
    kill params
    do ##class(%IPM.Python.Exporter).ResolveParameters(.params, 0)
    do $$$AssertEquals(params("ExportPythonDependencies"), 0)
    do ##class(%IPM.Python.Exporter).ResolveParameters(.params, 0)
    do $$$AssertEquals(params("KeepPythonWheels"), 1, "Resolving twice does not count as a flag")
    kill params("KeepPythonWheels")
    do ##class(%IPM.Python.Exporter).ResolveParameters(.params, 0)
    do $$$AssertEquals(params("KeepPythonWheels"), 0, "An explicit 0 leaves the wheels out")
    set params("PythonPlatforms") = "linux-x86_64"
    try {
        do ##class(%IPM.Python.Exporter).ResolveParameters(.params, 1)
        do $$$AssertFailure("Expected an error")
    } catch ex {
        do $$$AssertTrue(ex.DisplayString() [ "cannot be used with -export-python-deps 0")
    }
}

}
