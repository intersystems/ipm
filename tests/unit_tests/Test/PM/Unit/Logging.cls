Include (%IPM.Common, %IPM.Formatting)

Class Test.PM.Unit.Logging Extends %UnitTest.TestCase
{
/// Custom directory to use to store log files using the -log-dir flag
Property CustomOutputDir As %String;

/// Default log file directory
Property DefaultLogFileDir As %String;

Method OnBeforeAllTests() As %Status
{
    set sc = $$$OK
    try {
        // Set default property values
        set ..DefaultLogFileDir = ##class(%File).NormalizeDirectory(##class(%File).ManagerDirectory() _ "/ipm-logs/"_$zconvert($namespace, "l") _ "/")
        set ..CustomOutputDir = ..GetModuleDir("logging", "custom-dir")

        // Delete any log files that may already exist
        $$$ThrowOnError(..CleanLogFileDir(..CustomOutputDir))
        $$$ThrowOnError(..CleanLogFileDir(..DefaultLogFileDir))
    } catch ex {
        set sc = ex.AsStatus()
    }
    return sc
}


Method OnAfterOneTest() As %Status
{
    set sc = $$$OK
    try {
        do ..KillLogManagerSingleton()
        // Make test environment clean by uninstalling all modules at the end of each test
        $$$ThrowOnError(##class(%IPM.Main).Shell("uninstall -all"))

        // Delete any log files created under either the default path or custom path
        $$$ThrowOnError(..CleanLogFileDir(..CustomOutputDir))
        $$$ThrowOnError(..CleanLogFileDir(..DefaultLogFileDir))
    } catch ex {
        set sc = ex.AsStatus()
    }
    return sc
}

/// Tests that InitializeLog() creates the .txt and .jsonl log files
Method TestInstantiation()
{
    set logMgr = ##class(%IPM.General.LogManager).%Get()

    // Replicating a commandInfo object for this test
    set command = "install logging-test"
    set commandInfo = "install"
    set commandInfo("logMgr") = logMgr
    set commandInfo("parameters","module") = "logging-test"

    set sc = logMgr.InitializeLog(command, .commandInfo)
    do $$$AssertStatusOK(sc, "Log manager initializes successfully.")
    do $$$AssertTrue(logMgr.Initialized, "Log manager is marked as initialized.")
}

/// Tests that InitializeLog() does not create the .txt and jsonl log files when no commandInfo is provided
Method TestInstantiationWithoutCommandInfo()
{
    set logMgr = ##class(%IPM.General.LogManager).%Get()

    // Setting a command for this test but no commandInfo
    set command = "install logging-test"

    set sc = logMgr.InitializeLog(command, .commandInfo)
    do $$$AssertStatusOK(sc, "Log manager initializes without command info.")
    do $$$AssertNotTrue(logMgr.Initialized, "Log manager is marked as not initialized when no commandInfo given.")
}

/// Tests writing to the log files with various log levels and scenarios
Method TestWritingToLogs()
{
    // Instantiate log manager before writing to logs
    set logMgr = ##class(%IPM.General.LogManager).%Get()
    set command = "install logging-test"
    set commandInfo = "install"
    set commandInfo("logMgr") = logMgr
    set commandInfo("parameters","module") = "logging-test"
    $$$ThrowOnError(logMgr.InitializeLog(command, .commandInfo))

    // Writing a normal message should succeed
    set message = "test log message"
    set sc = logMgr.WriteLogLine(message, $$$Info)
    do $$$AssertStatusOK(sc, "Writing a valid log line succeeds.")
    set stream=##class(%Stream.FileCharacter).%New()
    do stream.LinkToFile(logMgr.TxtFilePath)
    set contents = stream.Read(5000)
    do $$$AssertTrue(contents[message, "Log file contains the written message.")

    // Writing a log line with an invalid level should fail
    set sc = logMgr.WriteLogLine("Invalid Log Level", "INVALID")
    do $$$AssertStatusNotOK(sc, "Writing a log line with an invalid level fails.")

    // Writing a log line with an un-initialized log manager should succeed and not care about log level
    kill logMgr
    do ..KillLogManagerSingleton()
    set logMgr = ##class(%IPM.General.LogManager).%Get()
    set sc = logMgr.WriteLogLine("Un-initialized log manager test", "INVALID")
    do $$$AssertStatusOK(sc, "Writing a log line with an un-initialized log manager succeeds.")
}

/// Tests writing formatted text to the log files
Method TestFormattedText()
{
    // Instantiate log manager before writing to logs
    set logMgr = ##class(%IPM.General.LogManager).%Get()
    set command = "install logging-test"
    set commandInfo = "install"
    set commandInfo("logMgr") = logMgr
    set commandInfo("parameters","module") = "logging-test"
    set commandInfo("data", "LogFileDir") = ..CustomOutputDir
    $$$ThrowOnError(logMgr.InitializeLog(command, .commandInfo))

    set line = $$$FormatText("Test formatting a warning with error code %1", "12345")
    set sc = logMgr.WriteLogLine(line, $$$Warning)
    do $$$AssertStatusOK(sc, "Writing a formatted warning log line succeeds.")
}

/// Tests that Finalize() keeps the log open inside a ShellInternal() call nested deeper than the one that initialized the log, and closes it at the same depth
Method TestFinalizeInNestedShell()
{
    set logMgr = ##class(%IPM.General.LogManager).%Get()
    set command = "install logging-test"
    set commandInfo = "install"
    set commandInfo("logMgr") = logMgr
    set commandInfo("parameters","module") = "logging-test"

    // The variable is scoped by "new" so it is gone when the test method returns.
    // Depth 2 stands for a test run inside another shell command, such as "verify".
    new $$$ShellInternalDepth
    set $$$ShellInternalDepth = 2
    $$$ThrowOnError(logMgr.InitializeLog(command, .commandInfo))

    set $$$ShellInternalDepth = 3
    $$$ThrowOnError(logMgr.Finalize())
    do $$$AssertTrue(logMgr.Initialized, "Finalize() leaves the log open in a nested shell command.")

    set $$$ShellInternalDepth = 2
    $$$ThrowOnError(logMgr.Finalize())
    do $$$AssertNotTrue(logMgr.Initialized, "Finalize() closes the log in the shell command that initialized it.")
}

/// For a given directory, deletes the log files in that location (.txt and .jsonl files)
ClassMethod CleanLogFileDir(directory As %String) As %Status [ Internal ]
{
    set sc = $$$OK
    try {
        set files = ##class(Test.PM.Unit.Logging).GetLogFilesInDir(directory)

        // Delete all .txt files
        set txtFiles = files.%Get("txt")
        set ptr = 0
        while $listnext(txtFiles, ptr, file) {
            set deleted = ##class(%File).Delete(file)
            if 'deleted {
                $$$ThrowStatus($$$ERROR($$$GeneralError,$$$FormatText("Failed to delete file: %1",file)))
            }
        }

        // Delete all .jsonl files
        set jsonlFiles = files.%Get("jsonl")
        set ptr = 0
        while $listnext(jsonlFiles, ptr, file) {
            set deleted = ##class(%File).Delete(file)
            if 'deleted {
                $$$ThrowStatus($$$ERROR($$$GeneralError,$$$FormatText("Failed to delete file: %1",file)))
            }
        }
    } catch (ex) {
        set sc = ex.AsStatus()
    }
    return sc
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


/// Returns the normalized path to a test data directory under `_data`.
/// @Argument subfolders	Subdirectory names to append under `_data`.
ClassMethod GetModuleDir(subfolders... As %String) As %String
{
  set testRoot = ##class(%File).NormalizeDirectory($get(^UnitTestRoot))
  set testRoot = ##class(%File).GetDirectory(testRoot)
  set moduleDir = ##class(%File).Construct(testRoot, "_data", subfolders...)
  set moduleDir = ##class(%File).NormalizeDirectory(moduleDir)
  quit moduleDir
}

/// Kills the log manager singleton to ensure that subsequent tests start with a fresh instance
ClassMethod KillLogManagerSingleton()
{
    kill ^||%IPM.Singleton("%IPM.General.LogManager",$namespace)
}

}
