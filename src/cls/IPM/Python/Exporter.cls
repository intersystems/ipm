Include %IPM.Formatting

/// Collects the wheels that let a package install its Python dependencies without the network, on every export target.
/// The modules in a package share one Python folder once installed, so their requirements are resolved together.
/// <example>
/// set exporter = ##class(%IPM.Python.Exporter).%New(packaged, unpackaged, .params)
/// do exporter.Run()
/// do exporter.CopyTo(module, targetDirectory)
/// </example>
/// Layout of what <method>CopyTo</method> adds beside a module's module.xml:
/// <pre>
/// requirements.txt                          from the module's source
/// pylock.toml                               from the source, or generated when targets are named and uv is available
/// python-wheels/*.whl                       exported wheels for every target
/// python-wheels/locked-requirements.txt     only with a pylock.toml
/// </pre>
Class %IPM.Python.Exporter Extends %RegisteredObject
{

/// Longest list of problems to put in an error. IRIS cuts the text of an error status at between 3000 and 4000 characters.
Parameter MAXERRORLENGTH = 3000;

/// Descriptions of the modules in the package that have Python dependencies
Property Packaged As %DynamicArray [ Private ];

/// Descriptions of the dependencies that are left out of the package
Property Unpackaged As %DynamicArray [ Private ];

/// Export targets, as returned by the targets operation of <class>%IPM.Python.Dependencies</class>
Property Targets As %DynamicArray [ Private ];

/// Whether the caller named the targets, which is also what asks for a lock file
Property HasNamedTargets As %Boolean [ Private ];

/// Holds one folder per module with what <method>CopyTo</method> adds. Deleted when this object closes.
Property WorkDirectory As %String(MAXLEN = "") [ Private ];

/// The parameters of the package or publish command
Property Params [ MultiDimensional, Private ];

/// The command that runs pip. Finding it runs a program, so it is only looked up once.
Property PipCaller As %List [ Private ];

/// Whether to show commands and their output
Property Verbose As %Boolean [ Private ];

/// Sets params("ExportPythonDependencies") from the flags of a package or publish command.
/// Naming targets turns the export on. Throws if it was turned off explicitly.
/// Also sets params("KeepPythonWheels"), which is 1 unless a flag says whether to export.
ClassMethod ResolveParameters(
	ByRef params,
	default As %Boolean) [ Internal ]
{
    set hasTargets = ($get(params("PythonVersions")) '= "") || ($get(params("PythonPlatforms")) '= "")
    if hasTargets && ($get(params("ExportPythonDependencies"), 1) = 0) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "-python-versions and -python-platforms cannot be used with -export-python-deps 0."))
    }
    if '$data(params("KeepPythonWheels")) {
        set params("KeepPythonWheels") = '$data(params("ExportPythonDependencies"))
    }
    set params("ExportPythonDependencies") = $select(hasTargets: 1, 1: $get(params("ExportPythonDependencies"), default))
}

/// packaged and unpackaged are lists of %IPM.Storage.Module. unpackaged are dependencies the package leaves out.
Method %OnNew(
	packaged As %ListOfObjects,
	unpackaged As %ListOfObjects,
	ByRef params) As %Status [ Private, ServerOnly = 1 ]
{
    set sc = $$$OK
    try {
        merge ..Params = params
        set ..Verbose = +$get(params("Verbose"))
        set versions = ..ToArray($get(params("PythonVersions")))
        set platforms = ..ToArray($get(params("PythonPlatforms")))
        set ..HasNamedTargets = (versions.%Size() + platforms.%Size()) > 0
        set ..Packaged = ..Describe(packaged)
        set ..Unpackaged = ..Describe(unpackaged)
        set ..Targets = []
        if ..HasNamedTargets || (..Packaged.%Size() > 0) {
            set ..Targets = ##class(%IPM.Python.Dependencies).Execute("targets", {"versions": (versions), "platforms": (platforms)})
        }
        set ..WorkDirectory = ##class(%IPM.Utils.File).CreateTempDirectory()
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

Method %OnClose() As %Status [ Private, ServerOnly = 1 ]
{
    if (..WorkDirectory '= "") && ##class(%File).DirectoryExists(..WorkDirectory) {
        // The package is complete by now, so a leftover temporary folder is not worth failing for.
        set sc = ##class(%IPM.Utils.File).RemoveDirectoryTree(..WorkDirectory)
        if $$$ISERR(sc) {
            do ##class(%IPM.General.LogManager).Warning("Could not remove the temporary folder " _ ..WorkDirectory _ ": " _ $system.Status.GetErrorText(sc))
        }
    }
    quit $$$OK
}

/// Returns the distinct, trimmed items of a comma-separated flag value.
ClassMethod ToArray(commaList As %String) As %DynamicArray [ Private ]
{
    set array = []
    set list = $listfromstring(commaList)
    set pointer = 0
    while $listnext(list, pointer, item) {
        set item = $zstrip(item, "<>W")
        if (item '= "") && '$data(seen(item)) {
            set seen(item) = ""
            do array.%Push(item)
        }
    }
    quit array
}

/// Returns descriptions of the modules that have requirements, a lock file or wheels whose dependencies pip should install.
ClassMethod Describe(modules As %ListOfObjects) As %DynamicArray [ Private ]
{
    set descriptions = []
    for i = 1:1:modules.Count() {
        set description = ##class(%IPM.Python.Dependencies).Describe(modules.GetAt(i))
        set isNeeded = (description.requirements '= "") || (description.lock '= "")
        set iterator = description.wheels.%GetIterator()
        while iterator.%GetNext(, .wheel) {
            set isNeeded = isNeeded || (wheel.flags = "")
        }
        if isNeeded {
            do descriptions.%Push(description)
        }
    }
    quit descriptions
}

/// Collects the wheels for every module. Throws, naming every problem found, if any target cannot be satisfied.
Method Run() [ Internal ]
{
    if ..Packaged.%Size() = 0 {
        quit
    }
    set input = {"modules": (..Packaged), "targets": (..Targets), "workDir": (..WorkDirectory)}
    do ..ThrowProblems("Cannot export the Python dependencies:", ##class(%IPM.Python.Dependencies).Execute("check", input).errors)

    set locked = []
    set unlocked = []
    set iterator = ..Packaged.%GetIterator()
    while iterator.%GetNext(, .module) {
        $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(..GetWheelsDirectory(module.name)))
        if module.lock '= "" {
            do locked.%Push(module)
        } else {
            do unlocked.%Push(module)
        }
    }
    if unlocked.%Size() > 0 {
        set uv = $select(..HasNamedTargets: ..FindUv(), 1: "")
        if uv '= "" {
            do ..GenerateLocks(uv, unlocked)
            set iterator = unlocked.%GetIterator()
            while iterator.%GetNext(, .module) {
                do locked.%Push(module)
            }
        } else {
            if ..HasNamedTargets {
                set message = "uv was not found, so pip resolves the Python dependencies and the package has no generated pylock.toml. "
                set message = message _ "pip cannot resolve every module for another platform. Install uv for a complete export: https://docs.astral.sh/uv/"
                write !, $$$FormattedLine($$$Yellow, "WARNING: " _ message)
            }
            do ..CollectWithPip(unlocked)
        }
    }
    do ..CollectLocked(locked)
    do ..RemoveDeclaredWheels()
    do ..WarnUnpackagedConflicts()
}

/// Copies the module's own files, as <method>CopySourceFiles</method> does, and what <method>Run</method> collected for it, into directory.
Method CopyTo(
	module As %IPM.Storage.Module,
	directory As %String) [ Internal ]
{
    do ..CopySourceFiles(module, directory)
    set collected = ..GetModuleDirectory(module.Name)
    if ##class(%File).DirectoryExists(collected) {
        // directory already holds other parts of the package.
        $$$ThrowOnError(##class(%IPM.Utils.File).CopyDir(collected, directory, 0))
    }
}

/// Copies the module's requirements.txt, the files it needs, and pylock.toml into directory.
ClassMethod CopySourceFiles(
	module As %IPM.Storage.Module,
	directory As %String) [ Internal ]
{
    if module.Root = "" {
        quit
    }
    for name = "requirements.txt", "pylock.toml" {
        if ##class(%File).Exists(##class(%File).Construct(module.Root, name)) {
            set files(name) = ""
        }
    }
    do ##class(%IPM.Python.Dependencies).GetIncludedFiles(module.Root, "requirements.txt", .files)
    set name = $order(files(""))
    while name '= "" {
        do ##class(%IPM.Utils.File).StageResourceFile(name, ##class(%File).Construct(module.Root, name), ##class(%File).Construct(directory, name))
        set name = $order(files(name))
    }
}

/// Copies the exported wheels that the module was installed with into directory, so that packaging it again keeps them.
ClassMethod CopyExportedWheels(
	module As %IPM.Storage.Module,
	directory As %String) [ Internal ]
{
    if module.Root = "" {
        quit
    }
    set name = ##class(%IPM.Python.Dependencies).#WHEELSDIRECTORY
    set source = ##class(%File).Construct(module.Root, name)
    if ##class(%File).DirectoryExists(source) {
        $$$ThrowOnError(##class(%IPM.Utils.File).CopyDir(source, ##class(%File).Construct(directory, name), 0))
    }
}

/// Returns the folder that holds what <method>CopyTo</method> adds for a module.
Method GetModuleDirectory(name As %String) As %String [ Private ]
{
    quit ##class(%File).NormalizeDirectory(##class(%File).Construct(..WorkDirectory, "modules", name))
}

/// Returns the folder that collects a module's exported wheels.
Method GetWheelsDirectory(name As %String) As %String [ Private ]
{
    quit ##class(%File).NormalizeDirectory(##class(%File).Construct(..GetModuleDirectory(name), ##class(%IPM.Python.Dependencies).#WHEELSDIRECTORY))
}

/// Throws one error that lists the problems below summary. Does nothing if there are none.
/// An error status has a limited length, so a list that does not fit is written out in full first.
ClassMethod ThrowProblems(
	summary As %String,
	problems As %DynamicArray) [ Private ]
{
    if problems.%Size() = 0 {
        quit
    }
    set list = ""
    set iterator = problems.%GetIterator()
    while iterator.%GetNext(, .problem) {
        set list = list _ $char(13, 10) _ "  " _ problem
    }
    set message = summary _ list
    if (problems.%Size() > 1) && ($length(message) > ..#MAXERRORLENGTH) {
        write !, message
        set message = summary _ " " _ problems.%Size() _ " problems, all listed above. The first are:" _ $extract(list, 1, ..#MAXERRORLENGTH) _ "..."
    }
    $$$ThrowStatus($$$ERROR($$$GeneralError, message))
}

/// Returns the command that runs uv, or "" if this machine does not have it.
Method FindUv() As %List [ Private ]
{
    set candidates = $listbuild($listbuild("uv"))
    try {
        set pip = ..GetPipCaller()
        if ($listlength(pip) = 3) && ($list(pip, *) = "pip") {
            set candidates = candidates _ $listbuild($listbuild($list(pip, 1), "-m", "uv"))
        }
    } catch ex {
        // uv does not need pip to be configured, and the download step reports a missing pip.
        do ex.Log()
    }
    set uv = ""
    set pointer = 0
    while (uv = "") && $listnext(candidates, pointer, candidate) {
        set output = ##class(%Stream.TmpCharacter).%New()
        if $$$ISOK(##class(%IPM.Utils.Module).RunCommand(..WorkDirectory, candidate _ $listbuild("--version"), .output, .output)) {
            set uv = candidate
        }
    }
    quit uv
}

/// Writes a pylock.toml for each module and points its description at it.
/// Everything is resolved together first. Each module's own lock file is then held to those versions.
Method GenerateLocks(
	uv As %List,
	modules As %DynamicArray) [ Private ]
{
    set lowest = ""
    set iterator = ..Targets.%GetIterator()
    while iterator.%GetNext(, .target) {
        if (lowest = "") || ($piece(target.version, ".", 2) < $piece(lowest, ".", 2)) {
            set lowest = $piece(target.version, ".", 1, 2)
        }
    }
    set options = $listbuild("--universal", "--python-version", lowest, "--only-binary", ":all:", "--format", "pylock.toml", "--no-header", "--quiet")
    set options = options _ ..GetAllFindLinks() _ ..GetIndexFlags()

    set jointLock = ##class(%File).Construct(..WorkDirectory, "pylock.toml")
    set constraints = ##class(%File).Construct(..WorkDirectory, "constraints.txt")
    set inputs = ""
    set iterator = modules.%GetIterator()
    while iterator.%GetNext(, .module) {
        set inputs = inputs _ ..GetUvInputs(module)
    }
    do ..RunUv(uv, inputs, constraints, jointLock, options)
    set pins = ##class(%File).Construct(..WorkDirectory, "joint-constraints.txt")
    do ##class(%IPM.Python.Dependencies).Execute("pins", {"lock": (jointLock), "out": (pins)})

    set iterator = modules.%GetIterator()
    while iterator.%GetNext(, .module) {
        set lock = ##class(%File).Construct(..GetModuleDirectory(module.name), "pylock.toml")
        if modules.%Size() = 1 {
            $$$ThrowOnError(##class(%IPM.Utils.File).CopyFile(jointLock, lock, 1))
            set base = ..WorkDirectory
        } else {
            do ..RunUv(uv, ..GetUvInputs(module), pins, lock, options)
            set base = ..GetModuleDirectory(module.name)
        }
        set directory = ##class(%IPM.Python.Dependencies).#WHEELSDIRECTORY
        set input = {"lock": (lock), "base": (base), "module": (module), "directory": (directory)}
        set module.located = ##class(%IPM.Python.Dependencies).Execute("relocate", input)
        set module.lock = lock
    }
}

/// Returns pip --find-links arguments for the wheels that every module in the package already has.
Method GetAllFindLinks() As %List [ Private ]
{
    set args = ""
    set iterator = ..Packaged.%GetIterator()
    while iterator.%GetNext(, .module) {
        set args = args _ ##class(%IPM.Python.Dependencies).GetFindLinks(module)
    }
    quit args
}

/// Returns the flags in -extra-pip-flags that say where to find packages. uv has the same ones.
Method GetIndexFlags() As %List [ Private ]
{
    set names = $listbuild("-i", "--index-url", "--extra-index-url", "-f", "--find-links", "--trusted-host")
    merge params = ..Params
    set flags = ##class(%IPM.Python.Installer).GetExtraPipFlags(.params)
    set found = ""
    set isValue = 0
    set pointer = 0
    while $listnext(flags, pointer, flag) {
        set isIndexFlag = $listfind(names, $piece(flag, "=")) > 0
        if isValue || isIndexFlag || (flag = "--no-index") {
            set found = found _ $listbuild(flag)
        }
        set isValue = isIndexFlag && (flag '[ "=")
    }
    quit found
}

/// Writes a requirements file that describes a module to uv and returns its path as a list.
Method GetUvInputs(module As %DynamicObject) As %List [ Private ]
{
    set file = ##class(%File).Construct(..WorkDirectory, "inputs-" _ module.name _ ".txt")
    do ##class(%IPM.Python.Dependencies).Execute("inputs", {"module": (module), "out": (file)})
    quit $listbuild(file)
}

/// Resolves the requirements files in inputs into a lock file. Throws with uv's explanation if it cannot.
Method RunUv(
	uv As %List,
	inputs As %List,
	constraints As %String,
	lock As %String,
	options As %List) [ Private ]
{
    do ..RunTool(uv _ $listbuild("pip", "compile") _ inputs _ $listbuild("-c", constraints, "-o", lock) _ options, "uv could not resolve the Python dependencies")
}

/// Downloads the wheels that each module's lock file gives for every target.
Method CollectLocked(modules As %DynamicArray) [ Private ]
{
    set sources = {}
    set iterator = ..Packaged.%GetIterator()
    while iterator.%GetNext(, .module) {
        set wheels = module.wheels.%GetIterator()
        while wheels.%GetNext(, .wheel) {
            do sources.%Set(##class(%File).GetFilename(wheel.path), wheel.path)
        }
    }

    // Check every module before downloading anything
    set gaps = []
    set iterator = modules.%GetIterator()
    while iterator.%GetNext(.i, .module) {
        set input = {"module": (module), "targets": (..Targets), "workDir": (..WorkDirectory), "sources": (sources)}
        set selected(i) = ##class(%IPM.Python.Dependencies).Execute("select", input)
        set gapIterator = selected(i).gaps.%GetIterator()
        while gapIterator.%GetNext(, .gap) {
            do gaps.%Push(gap)
        }
    }
    do ..ThrowProblems("Some Python dependencies have no wheel for a requested target. Another version may have one, which you can ask for in requirements.txt:", gaps)

    set problems = []
    set iterator = modules.%GetIterator()
    while iterator.%GetNext(.i, .module) {
        set directory = ..GetWheelsDirectory(module.name)
        set files = selected(i).files.%GetIterator()
        while files.%GetNext(, .file) {
            do ..Download(..Targets.%Get(file.target), $listbuild("--no-deps", "--require-hashes", "-r", file.path), directory, module.root)
        }
        set copies = selected(i).copies.%GetIterator()
        while copies.%GetNext(, .path) {
            $$$ThrowOnError(##class(%IPM.Utils.File).CopyFile(path, directory _ ##class(%File).GetFilename(path), 1))
        }
        set out = ##class(%File).Construct(directory, ##class(%IPM.Python.Dependencies).#LOCKEDREQUIREMENTS)
        do ##class(%IPM.Python.Dependencies).Execute("locked", {"module": (module), "targets": (..Targets), "out": (out)})

        // What a package needs is only in its wheel's metadata, so this has to wait for the download.
        set errors = ##class(%IPM.Python.Dependencies).Execute("unlocked", {"module": (module), "targets": (..Targets), "dirs": [(directory)]}).errors.%GetIterator()
        while errors.%GetNext(, .error) {
            do problems.%Push(error)
        }
    }
    do ..ThrowProblems("Cannot export the Python dependencies:", problems)
}

/// Resolves and downloads the modules' wheels with pip, one target at a time.
Method CollectWithPip(modules As %DynamicArray) [ Private ]
{
    set groups = ##class(%IPM.Python.Dependencies).Execute("groups", {"modules": (modules)})
    set problems = []
    set iterator = ..Targets.%GetIterator()
    while iterator.%GetNext(.number, .target) {
        set earlier = []
        try {
            set groupIterator = groups.%GetIterator()
            while groupIterator.%GetNext(.groupNumber, .group) {
                do earlier.%Push(..CollectGroup(group, target, number _ "-" _ groupNumber, earlier))
            }
        } catch ex {
            do problems.%Push(target.label _ ": " _ $system.Status.GetErrorText(ex.AsStatus()))
        }
    }
    do ..ThrowProblems("pip could not collect the Python dependencies:", problems)
}

/// Resolves and downloads the wheels of modules together for one target, and returns the folder with all of them.
/// Their versions are held to those in the earlier folders. id is unique to this target and these modules.
/// pip tests markers against this machine, so for another target it omits what only that target needs. Start over with
/// whatever the downloaded wheels say is missing until nothing is.
Method CollectGroup(
	modules As %DynamicArray,
	target As %DynamicObject,
	id As %String,
	earlier As %DynamicArray) As %String [ Private ]
{
    set cwd = $select(modules.%Size() = 1: modules.%Get(0).root, 1: ..WorkDirectory)
    set requirements = ##class(%File).Construct(..WorkDirectory, "requirements" _ id _ ".txt")
    set constraints = ##class(%File).Construct(..WorkDirectory, "constraints" _ id _ ".txt")
    set input = {"modules": (modules), "target": (target), "out": (requirements), "earlier": (earlier), "constraintsOut": (constraints)}
    set input.constraints = ##class(%File).Construct(..WorkDirectory, "constraints.txt")
    set input.extra = []
    set round = 0
    do {
        // A new folder each time, so that a version from an earlier round is not left behind
        set round = round + 1
        set directory = ##class(%File).NormalizeDirectory(##class(%File).Construct(..WorkDirectory, "target" _ id _ "-" _ round))
        $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(directory))
        do ##class(%IPM.Python.Dependencies).Execute("requirements", input)
        do ..Download(target, $listbuild("-r", requirements, "-c", constraints) _ ..GetAllFindLinks(), directory, cwd)
        set result = ##class(%IPM.Python.Dependencies).Execute("complete", {"modules": (modules), "target": (target), "dir": (directory)})
        set isIncomplete = result.missing.%Size() > 0
        set missing = result.missing.%GetIterator()
        while missing.%GetNext(, .requirement) {
            if $data(added(requirement)) {
                $$$ThrowStatus($$$ERROR($$$GeneralError, "pip did not download " _ requirement))
            }
            set added(requirement) = ""
            do input.extra.%Push(requirement)
        }
    } while isIncomplete

    set moduleWheels = result.wheels.%GetIterator()
    while moduleWheels.%GetNext(.name, .files) {
        set fileIterator = files.%GetIterator()
        while fileIterator.%GetNext(, .file) {
            $$$ThrowOnError(##class(%IPM.Utils.File).CopyFile(directory _ file, ..GetWheelsDirectory(name) _ file, 1))
        }
    }
    quit directory
}

/// Returns the command that runs pip. Throws if there is none.
Method GetPipCaller() As %List [ Private ]
{
    if ..PipCaller = "" {
        merge params = ..Params
        set ..PipCaller = ##class(%IPM.Lifecycle.Base).ResolvePipCaller(.params)
    }
    quit ..PipCaller
}

/// Runs pip download for one target.
Method Download(
	target As %DynamicObject,
	args As %List,
	directory As %String,
	cwd As %String) [ Private ]
{
    set command = ..GetPipCaller() _ $listbuild("download", "-d", directory, "--only-binary=:all:", "--python-version", target.version)
    if 'target.native {
        set iterator = target.platforms.%GetIterator()
        while iterator.%GetNext(, .platform) {
            set command = command _ $listbuild("--platform", platform)
            // pip works out the earlier macOS versions itself, and all of them together are too long for one command.
            quit:$extract(platform, 1, 6)="macosx"
        }
    }
    merge params = ..Params
    set command = command _ ##class(%IPM.Python.Installer).GetExtraPipFlags(.params)
    do ..RunTool(command _ args, "pip could not download the wheels for " _ target.label, cwd)
}

/// Runs a command, showing its output when verbose. Throws with the output if it fails.
Method RunTool(
	command As %List,
	failure As %String,
	cwd As %String = "") [ Private ]
{
    if ..Verbose {
        write !, "Running ", $listtostring(command, " ")
    }
    set output = ##class(%Stream.TmpCharacter).%New()
    // Not named sc, which $$$ThrowOnError assigns to
    set runStatus = ##class(%IPM.Utils.Module).RunCommand($select(cwd = "": ..WorkDirectory, 1: cwd), command, .output, .output)
    $$$ThrowOnError(output.Rewind())
    set text = ""
    while 'output.AtEnd {
        set line = output.ReadLine(, .readStatus)
        $$$ThrowOnError(readStatus)
        // Leaves room in the error status, which has a limited length
        set text = $extract(text _ $char(13, 10) _ "  " _ line, *-3000, *)
        if ..Verbose {
            write !, line
        }
    }
    if $$$ISERR(runStatus) {
        set failureStatus = $$$ERROR($$$GeneralError, failure _ ":" _ text)
        $$$ThrowStatus($$$EMBEDSC(failureStatus, runStatus))
    }
}

/// Removes exported wheels that the package already has as declared wheels.
Method RemoveDeclaredWheels() [ Private ]
{
    set iterator = ..Packaged.%GetIterator()
    while iterator.%GetNext(, .module) {
        set wheels = module.wheels.%GetIterator()
        while wheels.%GetNext(, .wheel) {
            set duplicate = ..GetWheelsDirectory(module.name) _ ##class(%File).GetFilename(wheel.path)
            if ##class(%File).Exists(duplicate) && '##class(%File).Delete(duplicate, .code) {
                $$$ThrowStatus($$$ERROR($$$GeneralError, "Failed to delete " _ duplicate _ ". OS error code: " _ -code))
            }
        }
    }
}

/// Warns about Python packages that the dependencies left out of this package need in another version.
/// Only a warning, because the version of the dependency that gets installed later may differ.
Method WarnUnpackagedConflicts() [ Private ]
{
    if ..Unpackaged.%Size() = 0 {
        quit
    }
    set directories = []
    set iterator = ..Packaged.%GetIterator()
    while iterator.%GetNext(, .module) {
        do directories.%Push(..GetWheelsDirectory(module.name))
    }
    set input = {"packaged": (..Packaged), "unpackaged": (..Unpackaged), "targets": (..Targets), "dirs": (directories)}
    set iterator = ##class(%IPM.Python.Dependencies).Execute("conflicts", input).warnings.%GetIterator()
    while iterator.%GetNext(, .warning) {
        write !, $$$FormattedLine($$$Yellow, "WARNING: " _ warning)
    }
}

}
