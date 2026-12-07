Include %IPM.Formatting

Class %IPM.ResourceProcessor.PythonWheel Extends %IPM.ResourceProcessor.Abstract
{

Parameter ATTRIBUTES As STRING = "Name,Directory,ExtraPipFlags";

Parameter DESCRIPTION As STRING = "Installs a Python wheel package.";

Parameter EXPORTSFROMROOT As BOOLEAN = 1;

Property Name As %IPM.DataType.PythonWheelName [ Required ];

Property Directory As %IPM.DataType.ResourceDirectory [ InitialExpression = "wheels" ];

Property ExtraPipFlags As %IPM.DataType.CommandLineArgs;

Method OnPhase(
	pPhase As %String,
	ByRef pParams,
	Output pResourceHandled As %Boolean = 0) As %Status
{
    if (pPhase = "Clean") {
        // Mark as handled to prevent fallback to generic cleanup
        // which tries to delete wheels as Studio documents
        // TODO: actually cleanup the python wheel. This is non-trivial because we don't want to delete the wheel if it's shared with other modules
        set pResourceHandled = 1
        quit $$$OK
    }

    if (pPhase '= "Initialize") {
        set pResourceHandled = 0
        quit $$$OK
    }

    try {
        set pResourceHandled = 1
        set verbose = $get(pParams("Verbose"))
        set root = ..ResourceReference.Module.Root
        set wheel = ##class(%File).NormalizeDirectory(..Directory, root)
        set wheel = ##class(%File).NormalizeFilename(..Name, wheel)

        if '##class(%File).Exists(wheel) {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Wheel file """_wheel_""" not found."))
        }

        if verbose {
            write !,"Installing wheel package """_wheel_"""..."
        }

        set target = ##class(%File).NormalizeDirectory("python", ##class(%File).ManagerDirectory())
        set quiet = ($data(pParams("Verbose")) && (pParams("Verbose") = 0))
        set pipArgs = $listbuild("install", wheel) _ $listfromstring(..ExtraPipFlags, " ")
        $$$ThrowOnError(##class(%IPM.Utils.Module).PipInstall(pipArgs, target, quiet, verbose, , .pParams))
    } catch ex {
        set pResourceHandled = 0
        // Special case: we want the installation of IPM to continue, even if the wheel package fails to install
        if (..ResourceReference.Module.Name = $$$IPMModuleName) {
            set errorText = ##class(%SYSTEM.Status).GetErrorText(ex.AsStatus())
            set errMsg = $$$FormatText("Skipping installation of python wheel '%1' due to error: '%2'. ", ..Name, errorText)
            set errMsg = errMsg _ "Please verify Python is correctly configured in IRIS. Otherwise you may need to install this wheel manually or from PyPI to use certain features of IPM."
            write !, $$$FormattedLine($$$Red, errMsg)
            return $$$OK
        }
        return ex.AsStatus()
    }
    return $$$OK
}

Method OnExportItem(
	pFullExportPath As %String,
	pItemName As %String,
	ByRef pItemParams,
	ByRef pParams,
	Output pItemHandled As %Boolean = 0) As %Status
{
    set pItemHandled = 0
    set verbose = $get(pParams("Verbose"))

    set source = ##class(%File).NormalizeDirectory(..Directory, ..ResourceReference.Module.Root)
    set source = ##class(%File).NormalizeFilename(..Name, source)
    set source = ##class(%File).NormalizeFilenameWithSpaces(source)

    set dir = ##class(%File).GetDirectory(pFullExportPath)
    if (##class(%File).Exists(dir)) && ('##class(%File).DirectoryExists(dir)) {
        return $$$ERROR($$$GeneralError, "File """_dir_""" exists and is not a directory. Failed to export item: "_..Name)
    }
    if '##class(%File).DirectoryExists(dir) {
        set sc = ##class(%IPM.Utils.File).CreateDirectoryChain(dir)
        if $$$ISERR(sc) {
            return sc
        }
    }
    if verbose {
        write !,"Copying wheel item '"_source_"' to '"_pFullExportPath_"'"
    }
    set pItemHandled = ##class(%File).CopyFile(source, pFullExportPath, 1, .return)
    if 'pItemHandled {
        return $$$ERROR($$$GeneralError, "Failed to copy "_source_" to "_pFullExportPath_", OS returned code: "_-return)
    }
    quit $$$OK
}

/// Stages the wheel at Directory/Name, unless Python dependencies are not exported.
Method OnStageForDatabasePackage(
	targetDir As %String,
	ByRef params) As %Status
{
    if '$get(params("ExportPythonDependencies"), 1) {
        quit $$$OK
    }
    set sc = $$$OK
    try {
        set sourcePath = ##class(%File).NormalizeFilename(..Name, ##class(%File).NormalizeDirectory(..Directory, ..ResourceReference.Module.Root))
        set destPath = ##class(%File).Construct(targetDir, ..Directory, ..Name)
        do ##class(%IPM.Utils.File).StageResourceFile(..ResourceReference.Name, sourcePath, destPath)
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

Method OnResolveChildren(
	ByRef pResourceArray,
	pCheckModuleOwnership As %Boolean) As %Status
{
    set key = $order(pResourceArray(""))
    if key = "" {
        quit $$$ERROR($$$GeneralError, "Empty resource array for PythonWheel resource processor: "_..Name)
    }
    set pResourceArray(key, "RelativePath") = ..Directory _"/"_..Name
    quit $$$OK
}

}
