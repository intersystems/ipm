Include %IPM.Formatting

/// Installs a module's Python dependencies, preferring the wheels in its package over the network.
Class %IPM.Python.Installer Extends %RegisteredObject [ Abstract ]
{

/// Installs the module's declared wheels, exported wheels and Python requirements:
/// <ol>
/// <li>All together from the package's own wheels, without the network.</li>
/// <li>If those are not enough, one declared wheel at a time and then the requirements, using the network.</li>
/// </ol>
/// Only the install, load and update commands install requirements. -bypass-py-deps skips step 2's requirements, but a
/// declared wheel in step 2 can still use the network for what it depends on.
/// A declared wheel with its own ExtraPipFlags is left to its resource processor. One for another platform is skipped if the
/// module also declares a wheel of the same Python package that fits this instance.
ClassMethod Install(
	module As %IPM.Storage.Module,
	ByRef params) [ Internal ]
{
    set description = ##class(%IPM.Python.Dependencies).Describe(module)
    set wheels = ..GetUnflaggedWheels(description)
    set exportedDir = ##class(%File).NormalizeDirectory(##class(%File).Construct(description.root, ##class(%IPM.Python.Dependencies).#WHEELSDIRECTORY))
    set hasExported = (description.root '= "") && ##class(%File).DirectoryExists(exportedDir)
    set isInstalling = $listfind($listbuild("install", "load", "update"), $get(params("cmd"))) > 0
    set bypass = +$get(params("BypassPyDeps"))
    set verbose = +$get(params("Verbose"))

    set requirements = ""
    if isInstalling {
        set requirements = description.requirements
        if hasExported {
            try {
                set requirements = ..ChooseRequirements(exportedDir, requirements)
            } catch ex {
                if 'bypass {
                    throw ex
                }
                // -bypass-py-deps asks to install the module without its Python dependencies when the package cannot provide them.
                write !, $$$FormattedLine($$$Yellow, "WARNING: Skipping the Python requirements of " _ module.Name _ ". " _ $system.Status.GetErrorText(ex.AsStatus()))
                set requirements = ""
            }
        }
    }
    set offlineRequirements = $select(bypass && 'hasExported: "", 1: requirements)
    if bypass && verbose {
        write !, "Skipping installation of Python dependencies from the network because -bypass-py-deps is set."
    }

    if (wheels '= "") || (hasExported && (requirements '= "")) {
        set sc = ..InstallOffline(description, wheels, offlineRequirements, .params)
        if $$$ISOK(sc) && (offlineRequirements = requirements) {
            quit
        }
        // Without exported wheels, the package never claimed to have everything in requirements.txt.
        if $$$ISERR(sc) && ('hasExported) && (offlineRequirements '= "") {
            set sc = ..InstallOffline(description, wheels, "", .params)
        }
        if $$$ISERR(sc) && 'hasExported {
            do ..InstallEachWheel(module, .params)
        } elseif $$$ISERR(sc) {
            set message = "The wheels in the package of " _ module.Name _ " cannot provide all of its Python dependencies on this instance."
            if bypass {
                set message = message _ " Its requirements were not installed, because -bypass-py-deps is set."
            } else {
                set message = message _ " Using the network for the rest."
            }
            write !, $$$FormattedLine($$$Yellow, "WARNING: " _ message), !, $system.Status.GetErrorText(sc)
            do ..InstallEachWheel(module, .params)
        }
    }
    if (requirements '= "") && 'bypass {
        do ..InstallRequirements(description, requirements, .params)
    }
}

/// Returns the paths of the declared wheels that have no ExtraPipFlags and are not for another platform.
ClassMethod GetUnflaggedWheels(description As %DynamicObject) As %List [ Private ]
{
    set wheels = ""
    do ..GetWheelsForOtherPlatforms(description, .others)
    set iterator = description.wheels.%GetIterator()
    while iterator.%GetNext(, .wheel) {
        if (wheel.flags = "") && '$data(others(wheel.path)) {
            set wheels = wheels _ $listbuild(wheel.path)
        }
    }
    quit wheels
}

/// Sets others(path) for each declared wheel that does not fit this instance although another one of the same Python package does.
ClassMethod GetWheelsForOtherPlatforms(
	description As %DynamicObject,
	Output others) [ Private ]
{
    kill others
    set paths = []
    set hasSeveral = 0
    set iterator = description.wheels.%GetIterator()
    while iterator.%GetNext(, .wheel) {
        do paths.%Push(wheel.path)
        set package = $zconvert($piece(##class(%File).GetFilename(wheel.path), "-"), "L")
        set hasSeveral = hasSeveral || $data(packages(package))
        set packages(package) = ""
    }
    // Most modules have one wheel of each package, and then this does not need Embedded Python.
    if 'hasSeveral {
        quit
    }
    set iterator = ##class(%IPM.Python.Dependencies).Execute("unfit", {"paths": (paths)}).%GetIterator()
    while iterator.%GetNext(, .path) {
        set others(path) = ""
    }
}

/// Returns 1 for a declared wheel that this instance skips, because the module has another one that fits.
ClassMethod IsForOtherPlatform(resource As %IPM.Storage.ResourceReference) As %Boolean [ Private ]
{
    do ..GetWheelsForOtherPlatforms(##class(%IPM.Python.Dependencies).Describe(resource.Module), .others)
    quit $data(others(resource.Processor.GetWheelPath())) > 0
}

/// Returns the locked requirements in exportedDir if they cover this instance, or requirements.
/// pip skips every requirement whose marker does not match, so an uncovered instance would install nothing and succeed.
ClassMethod ChooseRequirements(
	exportedDir As %String,
	requirements As %String) As %String [ Private ]
{
    set locked = ##class(%File).Construct(exportedDir, ##class(%IPM.Python.Dependencies).#LOCKEDREQUIREMENTS)
    if '##class(%File).Exists(locked) {
        quit requirements
    }
    if ##class(%IPM.Python.Dependencies).Execute("covers", {"file": (locked)}).covers {
        quit locked
    }
    if requirements = "" {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "The Python dependencies in this package do not support Python " _ ..GetPythonVersion() _ ", and the package has no requirements.txt to install from instead."))
    }
    quit requirements
}

/// Installs wheels, a list of paths, and the requirements file from the package's own wheels.
/// Returns an error instead of throwing it, because <method>Install</method> then uses the network.
ClassMethod InstallOffline(
	description As %DynamicObject,
	wheels As %List,
	requirements As %String,
	ByRef params) As %Status [ Private ]
{
    set sc = $$$OK
    try {
        set offline = $listbuild("--no-index", "--only-binary=:all:") _ ##class(%IPM.Python.Dependencies).GetFindLinks(description)
        set extra = ..GetExtraPipFlags(.params)
        // pip rejects a wheel without a hash alongside requirements that have them, so the wheels then need their own call.
        set isSeparate = (requirements = "")
        if (wheels '= "") && 'isSeparate {
            set isSeparate = ##class(%IPM.Python.Dependencies).Execute("hashes", {"file": (requirements)}).hasHashes
        }
        if (wheels '= "") && isSeparate {
            do ..PipInstall($listbuild("install") _ offline _ wheels, description.root, .params, 1, 1)
            set wheels = ""
        }
        if requirements '= "" {
            set version = $listbuild("--python-version", ..GetPythonVersion())
            do ..PipInstall($listbuild("install") _ offline _ version _ wheels _ $listbuild("-r", requirements) _ extra, description.root, .params, 1, 1)
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// Installs the wheels that <method>HandlesResource</method> accepts one at a time, using the network for what they depend on.
ClassMethod InstallEachWheel(
	module As %IPM.Storage.Module,
	ByRef params) [ Private ]
{
    set orderedResourceList = module.GetOrderedResourceList()
    set key = ""
    for {
        #dim resource As %IPM.Storage.ResourceReference
        set resource = orderedResourceList.GetNext(.key)
        quit:key=""
        if ..HandlesResource(resource) && '..IsForOtherPlatform(resource) {
            $$$ThrowOnError(resource.Processor.OnPhase("Initialize", .params))
        }
    }
}

/// Returns 1 for a declared wheel that <method>Install</method> installs along with the others, or skips.
ClassMethod HandlesResource(resource As %IPM.Storage.ResourceReference) As %Boolean [ Internal ]
{
    if ('$isobject(resource.Processor)) || ('resource.Processor.%IsA("%IPM.ResourceProcessor.PythonWheel")) {
        quit 0
    }
    if resource.IsTestScoped() {
        quit 0
    }
    if resource.Processor.ExtraPipFlags '= "" {
        quit ..IsForOtherPlatform(resource)
    }
    // The resource processor reports a missing file.
    quit ##class(%File).Exists(resource.Processor.GetWheelPath())
}

/// Installs a requirements file using the network and the package's own wheels. Throws if pip fails.
/// The locked requirements do not say where to find packages, so that comes from requirements.txt.
ClassMethod InstallRequirements(
	description As %DynamicObject,
	requirements As %String,
	ByRef params) [ Private ]
{
    set prefix = "[" _ $namespace _ "|" _ description.name _ "]" _ $char(9) _ "requirements.txt "
    write !, prefix, "START"
    set optionsFile = ""
    set sc = $$$OK
    try {
        set args = $listbuild("install", "-r", requirements)
        if (requirements '= description.requirements) && (description.requirements '= "") {
            set optionsFile = ##class(%File).TempFilename("txt")
            if ##class(%IPM.Python.Dependencies).Execute("options", {"file": (description.requirements), "out": (optionsFile)}).hasOptions {
                set args = args _ $listbuild("-r", optionsFile)
            }
        }
        set args = args _ $listbuild("--python-version", ..GetPythonVersion(), "--only-binary=:all:")
        set args = args _ ##class(%IPM.Python.Dependencies).GetFindLinks(description) _ ..GetExtraPipFlags(.params)
        do ..PipInstall(args, description.root, .params, 1)
    } catch ex {
        set sc = ex.AsStatus()
    }
    if optionsFile '= "" {
        // Only a small temporary file is left behind if this fails.
        do ##class(%File).Delete(optionsFile)
    }
    write !, prefix, $select($$$ISOK(sc): "SUCCESS", 1: "FAILURE")
    $$$ThrowOnError(sc)
}

/// Runs pip install into the instance's shared Python folder. Throws if pip fails.
/// pip's output is hidden when Verbose is 0. isQuiet also hides it when Verbose is not set. pip's output for a failure
/// is always shown, unless isOptional.
ClassMethod PipInstall(
	args As %List,
	cwd As %String = "",
	ByRef params,
	isQuiet As %Boolean = 0,
	isOptional As %Boolean = 0) [ Internal ]
{
    set target = ##class(%File).NormalizeDirectory("python", $system.Util.ManagerDirectory())
    set verbose = +$get(params("Verbose"))
    set quiet = ('verbose) && (isQuiet || ($data(params("Verbose")) > 0))
    $$$ThrowOnError(##class(%IPM.Utils.Module).PipInstall(args, target, quiet, verbose, cwd, .params, isOptional))
}

/// Returns the flags from -extra-pip-flags as a list, without the empty items that repeated spaces would give.
ClassMethod GetExtraPipFlags(ByRef params) As %List [ Internal ]
{
    quit $listfromstring($zstrip($get(params("ExtraPipFlags")), "<=>W"), " ")
}

/// Returns the full Python version of this instance, such as 3.12.3.
ClassMethod GetPythonVersion() As %String [ Internal ]
{
    do ##class(%IPM.Python.Dependencies).CheckEmbeddedPython()
    set info = ##class(%SYS.Python).Import("sys")."version_info"
    quit info.major _ "." _ info.minor _ "." _ info.micro
}

}
