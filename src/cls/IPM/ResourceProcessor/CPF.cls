Include %IPM.Formatting

Class %IPM.ResourceProcessor.CPF Extends (%IPM.ResourceProcessor.Abstract, %IPM.ResourceProcessor.CustomPhaseMixin)
{

/// Comma-separated list of resource attribute names that this processor uses
Parameter ATTRIBUTES As STRING = "Name,Directory,Phase,CustomPhase,When";

/// Description of resource processor class (shown in UI)
Parameter DESCRIPTION As STRING = "Merges the specified CPF file in the specified lifecycle phase (""Initialize"" by default).";

/// Directory containing the CPF file to merge
Property Directory As %IPM.DataType.ResourceDirectory [ InitialExpression = "cpf" ];

/// FileN ame of the CPF merge file
Property Name As %IPM.DataType.ResourceName [ Required ];

/// The phase before/after which the CPF file should be merged
Property Phase As %IPM.DataType.PhaseName [ InitialExpression = "Initialize" ];

/// When to merge the CPF file: Before or After the specified phase. This only applies to the standard phases.
Property When As %IPM.DataType.PhaseWhen [ InitialExpression = "Before" ];

Method OnBeforePhase(
	pPhase As %String,
	ByRef pParams) As %Status
{
    if (..When = "Before") && (..Phase = pPhase) && (..CustomPhase = "") {
        quit ..DoMerge(.pParams)
    }
    quit $$$OK
}

Method OnAfterPhase(
	pPhase As %String,
	ByRef pParams) As %Status
{
    if (..When = "After") && (..Phase = pPhase) && (..CustomPhase = "") {
        quit ..DoMerge(.pParams)
    }
    quit $$$OK
}

Method OnCustomPhase(
	pCustomPhase As %String,
	ByRef pParams) As %Status
{
    if (..CustomPhase = pCustomPhase) {
        quit ..DoMerge(.pParams)
    }
    quit $$$OK
}

Method OnPhase(
	pPhase As %String,
	ByRef pParams,
	Output pResourceHandled As %Boolean = 0) As %Status
{
    // CPF resources don't need any cleanup during Clean phase
    // Mark as handled to prevent the generic resource cleanup code from trying to delete them
    // as if they were classes/routines, which causes error `#5006: File name is invalid`
    if (pPhase = "Clean") {
        set pResourceHandled = 1
    }
    quit $$$OK
}

/// Steers the per-item export to <SourcesRoot>/<Directory>/<Name> so the file lands
/// where DoMerge will look for it after install.
Method OnResolveChildren(
	ByRef pResourceArray,
	pCheckModuleOwnership As %Boolean) As %Status
{
    set key = $order(pResourceArray(""))
    if (key = "") {
        quit $$$ERROR($$$GeneralError, "Empty resource array for CPF resource processor: " _ ..Name)
    }
    set pResourceArray(key, "RelativePath") = ..GetRelativePath()
    quit $$$OK
}

/// Copies the CPF file into the export directory. The default routine export path fails for
/// CPF resources with `ERROR #6080: Can not export 'CPF' type in %RO format`.
Method OnExportItem(
	pFullExportPath As %String,
	pItemName As %String,
	ByRef pItemParams,
	ByRef pParams,
	Output pItemHandled As %Boolean = 0) As %Status
{
    set pItemHandled = 0
    set verbose = $get(pParams("Verbose"))
    set source = ..GetSourceFile()

    set destDir = ##class(%File).GetDirectory(pFullExportPath)
    if ##class(%File).Exists(destDir) && '##class(%File).DirectoryExists(destDir) {
        quit $$$ERROR($$$GeneralError, "File '" _ destDir _ "' exists and is not a directory. Failed to export CPF item: " _ ..Name)
    }
    if '##class(%File).DirectoryExists(destDir) {
        $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(destDir))
    }
    if verbose {
        write !, "Copying CPF item '" _ source _ "' to '" _ pFullExportPath _ "'"
    }
    set pItemHandled = ##class(%File).CopyFile(source, pFullExportPath, 1, .return)
    if 'pItemHandled {
        quit $$$ERROR($$$GeneralError, "Failed to copy " _ source _ " to " _ pFullExportPath _ ", OS returned code: " _ -return)
    }
    quit $$$OK
}

/// Resolves the absolute path of the CPF source file. Throws if the file is missing.
Method GetSourceFile() As %String [ Private ]
{
    set root = ..ResourceReference.Module.Root
    set sourcesRoot = ..ResourceReference.Module.SourcesRoot
    set dir = ##class(%File).Construct(root, sourcesRoot, ..Directory)
    set filename = ##class(%File).NormalizeFilename(..Name, dir)
    if (filename = "") || ('##class(%File).Exists(filename)) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, $$$FormatText("CPF file '%1' not found in directory '%2'", ..Name, dir)))
    }
    return filename
}

/// Returns the CPF file's path relative to the module root.
Method GetRelativePath() As %String [ Private ]
{
    return ##class(%File).Construct(..ResourceReference.Module.SourcesRoot, ..Directory, ..Name)
}

Method OnStageForDatabasePackage(
	targetDir As %String,
	ByRef params) As %Status
{
    set sc = $$$OK
    try {
        set relativePath = ..GetRelativePath()
        set sourcePath = ##class(%File).NormalizeFilename(##class(%File).Construct(..ResourceReference.Module.Root, relativePath))
        do ##class(%IPM.Utils.File).StageResourceFile(..ResourceReference.Name, sourcePath, ##class(%File).Construct(targetDir, relativePath))
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

Method DoMerge(ByRef pParams) As %Status
{
    set tempFile = ""
    set sc = $$$OK
    try {
        set verbose = $get(pParams("Verbose"))
        set filename = ..GetSourceFile()

        // Read the CPF file and evaluate system expressions
        set inputStream = ##class(%Stream.FileCharacter).%New()
        $$$ThrowOnError(inputStream.LinkToFile(filename))

        // Create a temporary file for the processed CPF
        set tempFileManager = ##class(%IPM.Utils.TempFileManager).%Get(.status)
        $$$ThrowOnError(status)
        set tempFile = tempFileManager.GetTempFileName("cpf")
        $$$LogLine("Evaluating system expressions using temporary file at " _ tempFile)
        $$$LogLine("")
        set outputStream = ##class(%Stream.FileCharacter).%New()
        set outputStream.Filename = tempFile

        // Process each line, evaluating system expressions
        while 'inputStream.AtEnd {
            set line = inputStream.ReadLine()
            set processedLine = ##class(%IPM.Utils.Module).%EvaluateSystemExpression(line)
            set processedLine = ##class(%IPM.Utils.Module).%EvaluateMacro(processedLine)
            $$$ThrowOnError(outputStream.WriteLine(processedLine))
        }
        $$$ThrowOnError(outputStream.%Save())

        $$$LogLine("Merging CPF file: "_filename)
        if verbose {
            // OutputToDevice() without a len argument will rewind to the beginning of the stream
            $$$ThrowOnError(outputStream.OutputToDevice())
        }

        do ..MergeCPF(tempFile, filename)
    } catch ex {
        set sc = ex.AsStatus()
    }

    return sc
}

/// Merges file into the running instance. sourceFile is the name reported on failure,
/// since file may be a processed temporary copy. Defaults to file.
ClassMethod MergeCPF(
	file As %String,
	sourceFile As %String = "")
{
    // TODO The $zf(-100) callout is much slower than ##class(Config.CPF).Merge()
    //      Figure out why ##class(Config.CPF).Merge() doesn't work
    //      c.f. https://github.com/intersystems/ipm/pull/703#discussion_r1917290136

    set args($increment(args)) = "merge"
    set args($increment(args)) = ##class(%SYS.System).GetInstanceName()
    set args($increment(args)) = file

    // Child process output bypasses IRIS device redirection, so read it through a pipe and log each line as it arrives
    set device = "|CPIPE|MergeCPF"
    set io = $io
    // SetZEOF(1) configures current process to disable the <ENDOFFILE> error, and returns the prior ZEOF state
    set oldZEOF = $system.Process.SetZEOF(1)
    set output = ""
    try {
        do ##class(%SYS.System).WriteToConsoleLog("The InterSystems Package Manager (IPM) is running the following `iris` command: iris " _ args(1) _ " " _ args(2) _ " " _ args(3))

        // Opens a read command pipe and starts the `iris merge <instance name> <cpf file>` child process, and sets a 10 second timeout for opening the pipe
        open device:(/COMMAND="iris":/ARGS=args...:"R"):10
        if '$test {
            $$$ThrowStatus($$$ERROR($$$GeneralError, $$$FormatText("Unable to start 'iris merge' for CPF file '%1'", file)))
        }
        // Read each line of iris merge output, stripping whitespace + control characters and logging it with the
        // appropriate log level
        for {
            use device // Select the command pipe for reading
            read line
            set atEnd = ($zeof = -1)
            use io // Switch back to the caller's original device so logging doesn't go to the command pipe
            set line = $zstrip(line, "<>WC")
            if (line '= "") {
                set output = output _ $char(13, 10) _ line
                $$$LogLine(line, $select($extract(line, 1, 5) = "ERROR": $$$Error, 1: $$$Info))
            }
            if atEnd {
                quit
            }
        }
        set exitCode = $system.Process.PipeExitCode(device, .exitCodeStatus)
        close device
    } catch ex {
        close device
        use io
        do $system.Process.SetZEOF(oldZEOF)
        throw ex
    }
    use io
    do $system.Process.SetZEOF(oldZEOF)

    // $system.Process.PipeExitCode() will always return an integer code except if no exit code is available, in which case it returns ""
    if (exitCode '= 0) {
        set msg = $$$FormatText("Error merging CPF file '%1'. iris merge exited with '%2'", $select(sourceFile = "": file, 1: sourceFile), exitCode)
        set details = output _ $char(13, 10) _ "See messages.log for details."
        set sc = $$$ERROR($$$GeneralError, msg _ details)
        if (exitCode = "") {
            set sc = $$$EMBEDSC(sc, exitCodeStatus)
        }
        $$$ThrowStatus(sc)
    }
}

}
