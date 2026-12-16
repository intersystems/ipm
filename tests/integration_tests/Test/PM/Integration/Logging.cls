Include %IPM.Common

Class Test.PM.Integration.Logging Extends Test.PM.Integration.Base
{

/// Base Module for these tests
Parameter BaseModule As String = "base-mod";

/// Dependency module for these tests
Parameter DepModule As String = "dep-mod";

/// Module with a non-existent dependency (to throw install errors)
Parameter NonExistentDepMod As String = "non-existent-dep-mod";

/// Module with an <Invoke> with an <UNDEFINED> error to interrupt execution of a command
Parameter InterruptModule As String = "execution-interrupt-mod";

/// Module with an <Invoke> that runs a nested ShellInternal() call during its install
Parameter NestedShellModule As String = "nested-shell-mod";

/// Module whose CPF file runs a method that hangs during the merge
Parameter CPFRealTimeModule As String = "cpf-realtime-logging";

/// Custom directory to use to store log files using the -log-dir flag
Property CustomOutputDir As %String;

/// Default log file directory
Property DefaultLogFileDir As %String;

Method OnBeforeAllTests() As %Status
{
    set sc = $$$OK
    try {
        set $$$IPMTestDefaultLogDir = ##class(%File).NormalizeDirectory(##class(%File).ManagerDirectory() _ "/ipm-logs/"_$zconvert($namespace, "l") _ "/")
        set $$$IPMTestCustomLogDir = ..GetModuleDir("logging", "custom-dir")

        // Setup repos for Logging tests
        $$$ThrowOnError(##class(%IPM.Main).Shell("repo -delete-all"))
        $$$ThrowOnError(##class(%IPM.Main).Shell("repo -n logging-test -fs -path " _ ..GetModuleDir("logging")))

        // Delete any log files that may already exist
        do ##class(%IPM.Test.Utils).CleanLogFileDir()
    } catch ex {
        set sc = ex.AsStatus()
    }
    return sc
}

Method OnAfterAllTests() As %Status
{
    set sc = $$$OK
    try {
        // Delete repos for logging tests
        $$$ThrowOnError(##class(%IPM.Main).Shell("repo -delete -name logging-test"))
    } catch ex {
        set sc = ex.AsStatus()
    }
    return sc
}

Method OnAfterOneTest() As %Status
{
    set sc = $$$OK
    try {
        // Make test environment clean by uninstalling all modules at the end of each test
        $$$ThrowOnError(##class(%IPM.Main).Shell("uninstall -all"))

        // Delete any log files created under either the default path or custom path
        do ##class(%IPM.Test.Utils).CleanLogFileDir()
    } catch ex {
        set sc = ex.AsStatus()
    }
    return sc
}

/// Test install command and creation of log files at the default location
Method TestInstall()
{
    set commands = $listbuild("install -v " _ ..#BaseModule)
    do ..GenericLoggingTest(commands, $$$IPMTestDefaultLogDir)
}

/// Tests creation of a log file on the 'load' command
Method TestLoad()
{
    set commands = $listbuild("load " _ ..GetModuleDir("logging", "v1", "base-mod"))
    do ..GenericLoggingTest(commands, $$$IPMTestDefaultLogDir)
}

/// Tests that compiler output from a verbose 'load' is written to the .txt log file
Method TestLoadCapturesCompileOutput()
{
    set moduleDir = ..GetModuleDir("logging", "v1", "base-mod")
    $$$ThrowOnError(##class(%IPM.Main).Shell("load -v " _ moduleDir))

    set files = ..GetLogFilesInDir($$$IPMTestDefaultLogDir)
    set txtLogFile = $listget(files.%Get("txt"), 1)
    do $$$AssertTrue(..FileContains(txtLogFile, "BaseMod.Class1"), "Compiled class name is present in the txt log file")
}

/// Tests that pip output from installing a PythonWheel resource is written to the .txt log file
Method TestLoadCapturesPipOutput()
{
    set moduleDir = ..GetModuleDir("python-deps-tests", "lune-wheel-no-reqs")
    $$$ThrowOnError(##class(%IPM.Main).Shell("load " _ moduleDir))

    set files = ..GetLogFilesInDir($$$IPMTestDefaultLogDir)
    set txtLogFile = $listget(files.%Get("txt"), 1)
    do $$$AssertTrue(..FileContains(txtLogFile, "lune-1.6.2"), "pip output is present in the txt log file")
}

/// Tests that output from every resource type that produces IRIS output is written to the .txt log file
Method TestLoadCapturesAllResourceTypes()
{
    set moduleDir = ..GetModuleDir("logging", "v1", "all-resources-mod")
    $$$ThrowOnError(##class(%IPM.Main).Shell("load -v " _ moduleDir))

    set files = ..GetLogFilesInDir($$$IPMTestDefaultLogDir)
    set txtLogFile = $listget(files.%Get("txt"), 1)

    set expected = $listbuild(
        $listbuild("AllResources.SingleClass", "CLS resource"),
        $listbuild("AllResources.Pkg.PackagedClass", "PKG resource"),
        $listbuild("AllResources.inc", "INC resource"),
        $listbuild("AllResources.rtn", "MAC resource"),
        $listbuild("Imported global: ^AllResources", "GBL resource"),
        $listbuild("AllResources.Messages.LOC", "LOC resource")
    )
    set ptr = 0
    while $listnext(expected, ptr, item) {
        set $listbuild(text, description) = item
        do $$$AssertTrue(..FileContains(txtLogFile, text), "Output of " _ description _ " is present in the txt log file")
    }
}

/// Tests that the output of an iris merge is logged in real-time while the merge is still running.
/// NOTE: IRIS merge does not output Execute output in real-time, so we can only compare the IRIS Merge start and end messages to ensure that there are at least 1.5 seconds (the length of the hang in the executed method) between them
Method TestCPFMergeLogsInRealTime()
{
    set sc = ..ShellWithQuiesceRetry("load " _ ..GetModuleDir("logging", "v1", ..#CPFRealTimeModule))
    do $$$AssertStatusOK(sc, "Loaded " _ ..#CPFRealTimeModule)

    set files = ..GetLogFilesInDir($$$IPMTestDefaultLogDir)
    set txtLogFile = $listget(files.%Get("txt"), 1)
    set mergeStartTime = ##class(%IPM.Test.Utils).GetLogTimestamp(txtLogFile, "IRIS Merge of ")
    set mergeCompletedTime = ##class(%IPM.Test.Utils).GetLogTimestamp(txtLogFile, "IRIS Merge completed")
    do $$$AssertNotEquals(mergeStartTime, "", "Merge start message is in the log")
    do $$$AssertNotEquals(mergeCompletedTime, "", "Merge completion message is in the log")
    write !, "seconds between: ", ##class(%IPM.Test.Utils).SecondsBetween(mergeStartTime, mergeCompletedTime)
    do $$$AssertTrue(##class(%IPM.Test.Utils).SecondsBetween(mergeStartTime, mergeCompletedTime) >= 1.5, "Merge start message is logged before the merge exits")
}

/// Tests creation of a log file on the 'update' command
Method TestUpdate()
{
    set commands = $listbuild("install -no-log " _ ..#BaseModule _ " 1.0.0",
                              "update " _ ..#BaseModule _ " 2.0.0")
    do ..GenericLoggingTest(commands, $$$IPMTestDefaultLogDir)
}


/// Tests that a verbose 'update' of base-mod from 1.0.0 to 2.0.0 completes and that its log
/// files record the update, including the compile output of the classes that only exist in
/// 2.0.0 of base-mod and of its dependency dep-mod.
Method TestUpdateLogContents()
{
    set command = "update -v " _ ..#BaseModule _ " 2.0.0"
    $$$ThrowOnError(##class(%IPM.Main).Shell("install -no-log " _ ..#BaseModule _ " 1.0.0"))
    $$$ThrowOnError(##class(%IPM.Main).Shell(command))

    set installedVersion = ##class(%IPM.Storage.Module).NameOpen(..#BaseModule).VersionString
    do $$$AssertEquals(installedVersion, "2.0.0", ..#BaseModule _ " was updated to 2.0.0")
    set installedDepVersion = ##class(%IPM.Storage.Module).NameOpen(..#DepModule).VersionString
    do $$$AssertEquals(installedDepVersion, "2.0.0", ..#DepModule _ " was updated to 2.0.0")

    set files = ..GetLogFilesInDir($$$IPMTestDefaultLogDir)
    set fileCountsAsExpected = ($listlength(files.%Get("txt")) = 1) && ($listlength(files.%Get("jsonl")) = 1)
    do $$$AssertTrue(fileCountsAsExpected, "Created exactly 1 .txt and 1 .jsonl file as expected")

    set txtLogFile = $listget(files.%Get("txt"), 1)
    set jsonlLogFile = $listget(files.%Get("jsonl"), 1)
    do ..VerifyTxtFileContents(txtLogFile, command)
    do ..VerifyJsonlFileContents(jsonlLogFile, command)
    do $$$AssertTrue(..FileContains(txtLogFile, "BaseMod.Class2"), "Compile output of the " _ ..#BaseModule _ " class added in 2.0.0 is present in the txt log file")
    do $$$AssertTrue(..FileContains(txtLogFile, "DepMod.Class2"), "Compile output of the " _ ..#DepModule _ " class added in 2.0.0 is present in the txt log file")
    do $$$AssertTrue(..FileContains(txtLogFile, "This is BaseMod.UpdatePackage.V2::LogStep()"), "Update step log line is present in the txt log file.")
    break
}

/// Tests creation of a log file on the 'uninstall' command
Method TestUninstall()
{
    set commands = $listbuild("install -no-log " _ ..#BaseModule,
                              "uninstall -r " _ ..#BaseModule)
    do ..GenericLoggingTest(commands, $$$IPMTestDefaultLogDir)
}

/// Test that the -log-dir modifier creates log files in a specified location
Method TestOutputPath()
{
    set commands = $listbuild("install -v -log-dir " _ $$$IPMTestCustomLogDir _ " " _ ..#BaseModule)
    do ..GenericLoggingTest(commands, $$$IPMTestCustomLogDir)
}

/// Test that the -no-log flag does not create log files
Method TestNoLog()
{
    set command = "install -no-log " _ ..#BaseModule
    set sc = ##class(%IPM.Main).Shell(command)
    do $$$AssertStatusOK(sc, "Successfully installed " _ ..#BaseModule)

    set files = ..GetLogFilesInDir($$$IPMTestDefaultLogDir)
    do $$$AssertTrue($listlength(files.%Get("txt")) = 0, "No .txt log file created when -no-log flag provided")
    do $$$AssertTrue($listlength(files.%Get("jsonl")) = 0, "No .jsonl log file created when -no-log flag provided")
}

/// Tests log output in the case of an erroring IPM
/// Error cause: Install failure due to module referencing a dependency that it can't find in any repository
Method TestInstallFailure()
{
    set command = "install " _ ..#NonExistentDepMod
    set sc = ##class(%IPM.Main).Shell(command)
    do $$$AssertStatusNotOK(sc, "Install failure on " _ ..#NonExistentDepMod)

    set files = ..GetLogFilesInDir($$$IPMTestDefaultLogDir)
    set fileLengthsAsExpected = ($listlength(files.%Get("txt")) = 1) && ($listlength(files.%Get("jsonl")) = 1)
    do $$$AssertTrue(fileLengthsAsExpected, "Created exactly 1 .txt and 1 .jsonl file as expected")

    set txtLogFile = $listget(files.%Get("txt"), 1)
    set jsonlLogFile = $listget(files.%Get("jsonl"), 1)

    do ..VerifyTxtFileContents(txtLogFile, command, 1)
    do ..VerifyJsonlFileContents(jsonlLogFile, command, 1)
}

/// Test log output in the case of the execution being interrupted
/// Error cause: <UNDEFINED> in method called via an <Invoke> on the module
Method TestExecutionInterrupted()
{
    set command = "install " _ ..#InterruptModule
    set sc = ##class(%IPM.Main).Shell(command)
    do $$$AssertStatusNotOK(sc, "Install interrupted on " _ ..#InterruptModule)

    set files = ..GetLogFilesInDir($$$IPMTestDefaultLogDir)
    set fileLengthsAsExpected = ($listlength(files.%Get("txt")) = 1) && ($listlength(files.%Get("jsonl")) = 1)
    do $$$AssertTrue(fileLengthsAsExpected, "Created exactly 1 .txt and 1 .jsonl file as expected")

    set txtLogFile = $listget(files.%Get("txt"), 1)
    set jsonlLogFile = $listget(files.%Get("jsonl"), 1)

    do ..VerifyTxtFileContents(txtLogFile, command, 1)
    do ..VerifyJsonlFileContents(jsonlLogFile, command, 1)
}

/// Tests that only the outermost Finalize() closes the log and writes "Logging COMPLETE" when ShellInternal() calls are nested.
/// The module's Invoke runs a nested ShellInternal() call and then writes a marker line, which is only logged if the nested Finalize() left the log open.
Method TestNestedShellFinalize()
{
    set command = "install " _ ..#NestedShellModule
    $$$ThrowOnError(##class(%IPM.Main).Shell(command))

    set files = ..GetLogFilesInDir($$$IPMTestDefaultLogDir)
    set txtLogFile = $listget(files.%Get("txt"), 1)

    do $$$AssertTrue(..FileContains(txtLogFile, "Written after nested ShellInternal"), "Log file contains a log line written after a nested Finalize call.")

    set numCompleteLines = ..GetNumberOfStringsInFile(txtLogFile, "Logging COMPLETE")
    do $$$AssertEquals(numCompleteLines, 1, "Logging COMPLETE is written exactly once in " _ txtLogFile)

    // Also checks that Logging COMPLETE is the last line of each file
    do ..VerifyTxtFileContents(txtLogFile, command)
}

/// Tests that when performing an unsupported command, no log files are created.
Method TestNonSupportedCommand()
{
    set command = "repo -list"
    $$$ThrowOnError(##class(%IPM.Main).Shell(command))

    set files = ..GetLogFilesInDir($$$IPMTestDefaultLogDir)
    set noLogsCreated = ($listlength(files.%Get("txt")) = 0) && ($listlength(files.%Get("jsonl")) = 0)
    do $$$AssertTrue(noLogsCreated, "No log files created for an unsupported command")
}

/// Performs a generic logging test
/// Accepts a list of IPM command strings and runs each sequentially, checking their status
/// Then verifies the log files created using the logFileDir argument
/// Assumes that the last command (and that command only) is the one that creates the log files to be checked
///
/// Argument   commands    List of IPM command strings to be executed sequentially, with the last one expected to create the log files.
/// Argument   logFileDir  Directory where log files are expected to be created.
Method GenericLoggingTest(
	commands As %List,
	logFileDir As %String)
{
    set lastCommand = ""
    set ptr = 0
    while $listnext(commands, ptr, cmd) {
        $$$ThrowOnError(##class(%IPM.Main).Shell(cmd))
        set lastCommand = cmd
    }

    set files = ..GetLogFilesInDir(logFileDir)
    if ($listlength(files.%Get("txt")) '= 1) || ($listlength(files.%Get("jsonl")) '= 1) {
        $$$ThrowStatus($$$ERROR($$$GeneralError,"Expected exactly 1 .txt and 1 .jsonl file in VerifyLogFilesInDirectory() but that was not the case"))
    }
    set txtLogFile = $listget(files.%Get("txt"), 1)
    set jsonlLogFile = $listget(files.%Get("jsonl"), 1)

    do ..VerifyTxtFileContents(txtLogFile, lastCommand)
    do ..VerifyJsonlFileContents(jsonlLogFile, lastCommand)
}

/// Retrieves a %DynamicObject containing the names of .txt and .jsonl log files in the specified directory.
///
/// Return object:
/// {
///     "txt": <List of .txt log file names>,
///     "jsonl": <List of .jsonl log file names>
/// }
///
/// @Argument   directory   Directory to search for log files.
ClassMethod GetLogFilesInDir(directory As %String) As %DynamicObject [ Internal ]
{
    set files = {}

    // Compile all .txt files
    set txtFiles = ""
    set file = $zsearch(directory _ "*.txt")
    while file '="" {
        set txtFiles = txtFiles _ $listbuild(file)
        set file = $zsearch("")
    }

    // Compile all .jsonl files
    set jsonlFiles = ""
    set file = $zsearch(directory _ "*.jsonl")
    while file '="" {
        set jsonlFiles = jsonlFiles _ $listbuild(file)
        set file = $zsearch("")
    }

    do files.%Set("txt", txtFiles)
    do files.%Set("jsonl", jsonlFiles)
    return files
}

/// Verifies the contents of a .txt log file at a given path and command that created the file
/// Log files that are expected to have special output should not be checked using this method
Method VerifyTxtFileContents(
	fileName As %String,
	command As %String = "",
	checkForErrors As %Boolean = 0) [ Internal ]
{
    // Verify top-level info
    set expectedIPMVersion = "IPM Version: " _ ##class(%IPM.Storage.Module).NameOpen("zpm").VersionString
    set expectedCommand = "Command: '" _ command _ "'"
    set stream = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(stream.LinkToFile(fileName))
    set txtVersion = $zstrip(stream.ReadLine(), "*C")
    set txtCommand = $zstrip(stream.ReadLine(), "*C")
    do $$$AssertTrue(txtVersion [ expectedIPMVersion, "IPM version in txt file matches expected value")
    do $$$AssertTrue(txtCommand [ expectedCommand, "Command in txt file matches expected value")

    // Verify end message
    set expectedEndMessage = "[INFO] Logging COMPLETE"
    set secondLastLine = ""
    set lastLine = ""
    while 'stream.AtEnd {
        set secondLastLine = lastLine
        set lastLine = stream.ReadLine()
    }
    do $$$AssertTrue(lastLine [ expectedEndMessage, "End message is present in the txt log file")

    if checkForErrors {
        do $$$AssertTrue(secondLastLine [ $$$Error, "Message with log level [ERROR] is present in the txt log file")
    }
}

/// Verifies the contents of a .jsonl log file at a given path and command that created the file
/// Log files that are expected to have special output should not be checked using this method
Method VerifyJsonlFileContents(
	fileName As %String,
	command As %String = "",
	checkForErrors As %Boolean = 0) [ Internal ]
{
    // Verify top-level info
    set expectedIPMVersion = ##class(%IPM.Storage.Module).NameOpen("zpm").VersionString
    set expectedSchemaVersion = "https://raw.githubusercontent.com/intersystems/ipm/refs/heads/main/schemas/ipm-log/1.0.0/ipm-log.schema.json"
    set expectedCommand = command

    set stream = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(stream.LinkToFile(fileName))
    set header = $zstrip(stream.ReadLine(), "*C")
    set secondLastLine = ""
    set lastLine = ""
    while 'stream.AtEnd {
        set secondLastLine = lastLine
        set lastLine = stream.ReadLine()
    }

    set header = {}.%FromJSON(header)
    do $$$AssertEquals(header.%Get("ipm"), expectedIPMVersion, "IPM version in jsonl file matches expected value")
    do $$$AssertEquals(header.%Get("$schema"), expectedSchemaVersion, "Schema version in jsonl file matches expected value")
    do $$$AssertEquals(header.%Get("command"), expectedCommand, "Command in jsonl file matches expected value")

    // Verify end message
    set lastLine = {}.%FromJSON(lastLine)
    set endMessageIsAsExpected = (lastLine.%Get("level") = $$$Info) && (lastLine.%Get("message") = "Logging COMPLETE")
    do $$$AssertTrue(endMessageIsAsExpected, "End message is present in the jsonl log file")

    // Verify error message if expected
    if checkForErrors {
        set secondLastLine = {}.%FromJSON(secondLastLine)
        set errorMessageIsAsExpected = (secondLastLine.%Get("level") = "ERROR")
        do $$$AssertTrue(errorMessageIsAsExpected, "Message with log level [ERROR] is present in the jsonl log file")
    }
}

/// Returns number of times a string is contained in a file.
/// @Argument filePath	Path of the file to read.
/// @Argument string	Substring to search for.
ClassMethod GetNumberOfStringsInFile(
	filePath As %String,
	string As %String) As %List [ Internal ]
{
    set count = 0
    set lineNumber = 0
    set stream = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(stream.LinkToFile(filePath))
    while 'stream.AtEnd {
        set lineNumber = lineNumber + 1
        if stream.ReadLine() [ string {
            set count = count + 1
        }
    }
    return count
}

}
