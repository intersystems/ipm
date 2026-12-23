Include (%sySecurity, %IPM.Common)

Class %IPM.Test.Utils
{

/// Directory where log files are created when no -log-dir modifier is given. Set by <method>SetLogFileDirs</method>.
Property DefaultLogFileDir As %String;

/// Directory a test passes with -log-dir. Set by <method>SetLogFileDirs</method>.
Property CustomOutputDir As %String;

/// Calls a class method that returns a %Status. If it fails with ERROR #453 ("Cannot quiesce
/// the system for namespace reactivation"), waits 10 seconds and calls it once more.
/// IRIS 2026.3 preview intermittently fails namespace activation this way, and a retry after
/// a short wait succeeds as often as a first attempt.
/// <example>
/// set sc = ##class(%IPM.Test.Utils).CallWithQuiesceRetry("%IPM.Main", "Shell", "load /path/to/module")
/// </example>
ClassMethod CallWithQuiesceRetry(
	className As %String,
	methodName As %String,
	args...) As %Status
{
    set sc = $classmethod(className, methodName, args...)
    // A failed iris merge reports #453 only in its output, which IPM embeds in a general error.
    if $$$ISERR(sc) && ($system.Status.GetErrorText(sc) [ "#453") {
        hang 10
        set sc = $classmethod(className, methodName, args...)
    }
    return sc
}

/// Creates the namespace, its database and its default web application, retrying once on
/// a namespace activation failure (see <method>CallWithQuiesceRetry</method>).
/// Pass pEnableEnsemble = 0 to skip interoperability, which is slow to enable, when the namespace does not need it.
ClassMethod CreateNamespace(
	pNSName As %String,
	pEnableEnsemble As %Boolean = 1) As %Status
{
    return ..CallWithQuiesceRetry($classname(), "CreateNamespaceOnce", pNSName, pEnableEnsemble)
}

/// Skips the steps whose results already exist, so it is safe to call again after a failure.
ClassMethod CreateNamespaceOnce(pNSName As %String, pEnableEnsemble As %Boolean = 1) As %Status [ Internal ]
{
    new $namespace
    set tSC = $$$OK
    try {
        set oldNamespace = $namespace
        set $namespace = "%SYS"
        set tLowerName = $zconvert(pNSName,"L")

        set nsExists = ##class(Config.Namespaces).Exists(pNSName)
        set dbExists = ##class(Config.Databases).Exists(pNSName)

        //Create directories
        set tPath = ##class(%File).ManagerDirectory() _ pNSName
        if '##class(%File).DirectoryExists(tPath) {
            set tCreated = ##class(%File).CreateDirectory(tPath,.tResult)
            if 'tCreated {
                set tSC = $$$ERROR($$$GeneralError,"Error creating directory '"_tPath_"': "_tResult)
                quit
            }
        }

        set tWebPath = ##class(%File).NormalizeDirectory(##class(%File).ParentDirectoryName(##class(%File).ManagerDirectory()) _ "csp") _ pNSName
        if '##class(%File).DirectoryExists(tWebPath) {
            set tCreated = ##class(%File).CreateDirectory(tWebPath,.tResult)
            if 'tCreated {
                set tSC = $$$ERROR($$$GeneralError,"Error creating directory '"_tWebPath_"': "_tResult)
                quit
            }
        }

        // Create database
        if 'dbExists {
            set tSC = ##class(SYS.Database).CreateDatabase(tPath)
            if $$$ISERR(tSC) {
                quit
            }

            // Mount database
            set tDBProps("Directory") = tPath
            set tDBProps("MountRequired") = 1
            set tSC = ##class(Config.Databases).Create(pNSName,.tDBProps)
            if $$$ISERR(tSC) {
                quit
            }
            set Properties("MountRequired") = 1
            set tSC = ##class(Config.Databases).Modify(pNSName,.tDBProps)
            if $$$ISERR(tSC) {
                quit
            }
        }

        // Create namespace
        if 'nsExists {
            set tNSProps("Globals") = pNSName
            set tNSProps("Routines") = pNSName

            set tNSProps("Library") = "IRISLIB"
            set tNSProps("SysGlobals") = "IRISSYS"
            set tNSProps("SysRoutines") = "IRISSYS"
            set tNSProps("TempGlobals") = "IRISTEMP"

            set tSC = ##class(Config.Namespaces).Create(pNSName,.tNSProps)
            if $$$ISERR(tSC) {
                quit
            }
        }

        // Ensemble-enable namespace
        if pEnableEnsemble {
            // pFromInstall=1 (4th arg) suppresses HS-specific global mappings that would otherwise
            // point ^IRIS.Msg and its subscripts at HSLIB (read-only) on IRIS for Health.
            set tSC = ##class(%EnsembleMgr).EnableNamespace(pNSName,,,1)
            if $$$ISERR(tSC) {
                quit
            }
            // Map ^IRIS.Msg to the namespace's own database so LOC compilation can write message domains.
            set tMsgProps("Database") = pNSName
            for tMsgGlobal = "IRIS.Msg", "IRIS.MsgNames" {
                if ##class(Config.MapGlobals).Exists(pNSName, tMsgGlobal) {
                    set tSC = ##class(Config.MapGlobals).Modify(pNSName, tMsgGlobal, .tMsgProps)
                } else {
                    set tSC = ##class(Config.MapGlobals).Create(pNSName, tMsgGlobal, .tMsgProps)
                }
                if $$$ISERR(tSC) { quit }
            }
            if $$$ISERR(tSC) {
                quit
            }
            set tSC = ##class(Config.CPF).Write()
            if $$$ISERR(tSC) { quit }
            set tSC = ##class(Config.Map).MoveToActive()
            if $$$ISERR(tSC) { quit }
            set tSC = ##class(Config.Namespaces).Load(pNSName)
            if $$$ISERR(tSC) { quit }
        }

        // Create default web application
        set tWebProps("AutheEnabled") = $$$AutheCache + $$$AutheUnauthenticated
        set tWebProps("NameSpace") = pNSName
        set tWebProps("Path") = tWebPath
        set tWebProps("IsNameSpaceDefault") = 1
        if ##class(Security.Applications).Exists("/csp/"_tLowerName) {
            set tSC = ##class(Security.Applications).Modify("/csp/"_tLowerName,.tWebProps)
        } else {
            set tSC = ##class(Security.Applications).Create("/csp/"_tLowerName,.tWebProps)
        }
        if $$$ISERR(tSC) {
            quit
        }

        set $namespace = oldNamespace
        $$$ThrowOnError(##class(%IPM.Utils.Build).MapPackageEquivalently("%IPM",oldNamespace,pNSName))
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

ClassMethod DeleteNamespace(pNSName As %String) As %Status
{
    new $namespace
    set oldNamespace = $namespace
    set tFinalStatus = $$$OK
    try {
        set $namespace = "%SYS"
        set tLowerName = $zconvert(pNSName,"L")
        set tPath = ##class(%File).ManagerDirectory() _ pNSName
        set tWebPath = ##class(%File).NormalizeDirectory(##class(%File).ParentDirectoryName(##class(%File).ManagerDirectory()) _ "csp") _ pNSName

        // Delete Web Application
        set tSC = ##class(Security.Applications).Delete("/csp/"_tLowerName)
        set tFinalStatus = $$$ADDSC(tFinalStatus,tSC)

        // Delete namespace
        set tSC = ##class(Config.Namespaces).Delete(pNSName)
        set tFinalStatus = $$$ADDSC(tFinalStatus,tSC)

        // Close CSP connections for the namespace
        // (There were some issues with these processes locking the DB folder and preventing its deletion later.)
        set tSC = ..CloseConnectionsForNamespace(pNSName)
        set tFinalStatus = $$$ADDSC(tFinalStatus,tSC)

        // Delete secondary database
        set tSecondaryDB = pNSName_##class(%Library.EnsembleMgr).#SECONDARYSUFFIX
        set tEnsTempDB = pNSName_##class(%Library.EnsembleMgr).#TEMPSUFFIX
        for tOtherDB = tSecondaryDB,tEnsTempDB {
            set tSC = $$$OK
            // Absent unless the namespace was ensemble-enabled
            if '##class(Config.Databases).Exists(tOtherDB) {
                continue
            }
            set tDB = ##class(Config.Databases).Open(tOtherDB,,.tSC)
            if $isobject(tDB) {
                // Delete database
                set tSC = ##class(Config.Databases).Delete(tOtherDB)
                set tFinalStatus = $$$ADDSC(tFinalStatus,tSC)

                // Delete database file
                set tOtherPath = tDB.Directory
                set tSC = ##class(SYS.Database).DeleteDatabase(tOtherPath)
                set tFinalStatus = $$$ADDSC(tFinalStatus,tSC)
            } elseif $$$ISERR(tSC) {
                set tFinalStatus = $$$ADDSC(tFinalStatus,tSC)
            }
        }

        // Delete database
        set tSC = ##class(Config.Databases).Delete(pNSName)
        set tFinalStatus = $$$ADDSC(tFinalStatus,tSC)

        // Delete database file
        set tSC = ##class(SYS.Database).DeleteDatabase(tPath)
        set tFinalStatus = $$$ADDSC(tFinalStatus,tSC)

        // Delete directories
        set $namespace = oldNamespace
        set tDirRemoved = ##class(%IPM.Utils.File).RemoveDirectoryTree(tPath)
        if 'tDirRemoved {
            set tFinalStatus = $$$ADDSC(tFinalStatus,$$$ERROR($$$GeneralError,"Error removing directory '"_tPath_"'"))
        }

        set tDirRemoved = ##class(%IPM.Utils.File).RemoveDirectoryTree(tWebPath)
        if 'tDirRemoved {
            set tFinalStatus = $$$ADDSC(tFinalStatus,$$$ERROR($$$GeneralError,"Error removing directory '"_tWebPath_"'"))
        }
    } catch e {
        set tFinalStatus = $$$ADDSC(tFinalStatus,e.AsStatus())
    }
    quit tFinalStatus
}

ClassMethod CreateUser(
	pName As %String,
	pPassword As %String,
	pRoles As %String = "%All") As %Status
{
    new $namespace
    set tStatus = $$$OK
    try {
        set $namespace = "%SYS"
        set tStatus = ##class(Security.Users).Create(pName,pRoles,pPassword)
    } catch e {
        set tStatus = e.AsStatus()
    }
    quit tStatus
}

ClassMethod DeleteUser(pName As %String) As %Status
{
    new $namespace
    set tStatus = $$$OK
    try {
        set $namespace = "%SYS"
        set tStatus = ##class(Security.Users).Delete(pName)
    } catch e {
        set tStatus = e.AsStatus()
    }
    quit tStatus
}

ClassMethod CloseConnectionsForNamespace(pNamespace As %String) As %Status
{
    new $namespace
    set $namespace = "%SYS"
    set tStatus = $$$OK
    set tClosed = 0
    try {
        set tProcs = ##class(%SQL.Statement).%ExecDirect(,"select PID from %SYS.ProcessQuery where Namespace = ?",pNamespace)
        if (tProcs.%SQLCODE < 0) {
            set tStatus = $$$ERROR($$$SQLCode,tProcs.%SQLCODE,tProcs.%Message)
            quit
        }
        while tProcs.%Next(.tStatus) {
            set tProc = ##class(SYS.Process).%OpenId(tProcs.%Get("PID"))
            if $isobject(tProc) {
                set tStatus = $$$ADDSC(tStatus,tProc.Terminate())
            }
        }
    } catch e {
        set tStatus = e.AsStatus()
    }
    quit tStatus
}

/// Returns the UTC timestamp of format $zdatetime($ztimestamp, 3, 7, 3), such as "2026-12-10T14:42:33.123Z", at which the first line of the .txt log file
/// containing text was logged, or "" if no line contains it.
/// @Argument txtLogFile	Path of the .txt log file.
/// @Argument text			Text to look for in each log line.
ClassMethod GetLogTimestamp(
	txtLogFile As %String,
	text As %String) As %String [ Internal ]
{
    set stream = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(stream.LinkToFile(txtLogFile))
    while 'stream.AtEnd {
        // Log lines look like "2026-12-10T14:42:33.123Z [INFO] message"
        set line = stream.ReadLine()
        if line [ text {
            return $piece(line, " ", 1)
        }
    }
    return ""
}

/// Returns the seconds, including fractions, from firstTimeStamp to secondTimeStamp. Negative if secondTimeStamp is before firstTimeStamp.
/// @Argument firstTimeStamp	UTC timestamp in the log format, such as "2026-12-10T14:42:33.123Z".
/// @Argument secondTimeStamp	UTC timestamp in the log format.
ClassMethod SecondsBetween(
	firstTimeStamp As %String,
	secondTimeStamp As %String) As %Numeric [ Internal ]
{
    set firstH = $zdatetimeh(firstTimeStamp, 3, 7)
    set secondH = $zdatetimeh(secondTimeStamp, 3, 7)
    return (($piece(secondH, ",", 1) - $piece(firstH, ",", 1)) * 86400) + ($piece(secondH, ",", 2) - $piece(firstH, ",", 2))
}

/// Retrieves a %DynamicObject containing the names of .txt and .jsonl log files in the specified directory,
/// ordered by last-modified time from oldest to newest.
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

    do files.%Set("txt", ..GetLogFilesByModificationTime(directory, "txt"))
    do files.%Set("jsonl", ..GetLogFilesByModificationTime(directory, "jsonl"))
    return files
}

/// Returns log file paths ordered by their last-modified time.
/// @Argument directory	Directory to search for log files.
/// @Argument extension	Log file extension without a leading period.
ClassMethod GetLogFilesByModificationTime(directory As %String, extension As %String) As %List [ Internal, Private ]
{
    set statement = ##class(%SQL.Statement).%New()
    $$$ThrowOnError(statement.%PrepareClassQuery("%File", "FileSet"))
    set results = statement.%Execute(directory, "*." _ extension, "DateModified")
    $$$ThrowSQLIfError(results.%SQLCODE, results.%Message)

    set fileList = ""
    while results.%Next(.sc) {
        $$$ThrowOnError(sc)
        if results.%Get("Type") = "F" {
            set fileList = fileList _ $listbuild(results.%Get("Name"))
        }
    }
    $$$ThrowOnError(sc)
    return fileList
}

/// Sets <property>DefaultLogFileDir</property> to the directory where log files are created when
/// no -log-dir modifier is given, and <property>CustomOutputDir</property> to <var>customDir</var>.
/// Call it from OnBeforeAllTests().
/// @Argument   customDir   Directory the test passes with -log-dir. Leave empty if the test passes none.
Method SetLogFileDirs(customDir As %String = "") [ Internal ]
{
    set ..DefaultLogFileDir = ##class(%File).NormalizeDirectory(##class(%File).ManagerDirectory() _ "/ipm-logs/" _ $zconvert($namespace, "l") _ "/")
    set ..CustomOutputDir = customDir
}

/// Deletes the log files in <property>DefaultLogFileDir</property> and <property>CustomOutputDir</property>.
/// Call it from OnAfterAllTests().
Method CleanAllLogFileDirs() [ Internal ]
{
    do ..CleanLogFileDir(..DefaultLogFileDir)
    do ..CleanLogFileDir(..CustomOutputDir)
}

/// Deletes the .txt and .jsonl log files in <var>directory</var>. An empty <var>directory</var> is skipped.
/// Throws an error if a file cannot be deleted.
ClassMethod CleanLogFileDir(directory As %String) [ Internal ]
{
    if directory = "" {
        return
    }
    set files = ..GetLogFilesInDir(directory)
    for extension = "txt", "jsonl" {
        set fileList = files.%Get(extension)
        set filePtr = 0
        while $listnext(fileList, filePtr, file) {
            if '##class(%File).Delete(file) {
                $$$ThrowStatus($$$ERROR($$$GeneralError, $$$FormatText("Failed to delete file: %1", file)))
            }
        }
    }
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

}
