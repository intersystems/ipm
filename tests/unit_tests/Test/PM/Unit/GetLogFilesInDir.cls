/// Tests the ordering returned by <method>GetLogFilesInDir</method>.
Class Test.PM.Unit.GetLogFilesInDir Extends %UnitTest.TestCase
{

/// Verifies that both log file lists are ordered by last-modified time.
Method TestFilesAreReturnedInModificationOrder()
{
    set directory = ##class(%File).NormalizeDirectory("get-log-files-order-" _ $job, $$$FileTempDir)
    do ##class(%File).RemoveDirectoryTree(directory)
    $$$ThrowOnError(##class(%File).CreateDirectoryChain(directory))

    set olderFileName = "z-command_2026-01-02T00-00-00.000Z"
    set newerFileName = "a-command_2026-01-01T00-00-00.000Z"

    for extension = "txt", "jsonl" {
        set olderFile = directory _ olderFileName _ "." _ extension
        set newerFile = directory _ newerFileName _ "." _ extension
        do ..WriteFile(olderFile)
    }

    hang 1
    for extension = "txt", "jsonl" {
        set newerFile = directory _ newerFileName _ "." _ extension
        do ..WriteFile(newerFile)
    }

    set files = ##class(%IPM.Test.Utils).GetLogFilesInDir(directory)
    for extension = "txt", "jsonl" {
        set fileList = files.%Get(extension)
        do $$$AssertEquals($listget(fileList, 1), directory _ olderFileName _ "." _ extension, extension _ " list starts with the oldest modification time")
        do $$$AssertEquals($listget(fileList, 2), directory _ newerFileName _ "." _ extension, extension _ " list ends with the newest modification time")
    }
    do ##class(%File).RemoveDirectoryTree(directory)
}

/// Verifies that a single file is returned without adding another item.
Method TestSingleFileInDirectory()
{
    set directory = ##class(%File).NormalizeDirectory("get-log-files-single-" _ $job, $$$FileTempDir)
    do ##class(%File).RemoveDirectoryTree(directory)
    $$$ThrowOnError(##class(%File).CreateDirectoryChain(directory))

    set txtFile = directory _ "only-log.txt"
    do ..WriteFile(txtFile)

    set files = ##class(%IPM.Test.Utils).GetLogFilesInDir(directory)
    set txtFiles = files.%Get("txt")
    set jsonlFiles = files.%Get("jsonl")
    do $$$AssertEquals($listlength(txtFiles), 1, "The single .txt file is returned")
    do $$$AssertEquals($listget(txtFiles, 1), txtFile, "The .txt file path is returned")
    do $$$AssertEquals($listlength(jsonlFiles), 0, "No .jsonl files are returned")

    do ##class(%File).RemoveDirectoryTree(directory)
}

/// Verifies that an empty directory returns empty file lists.
Method TestEmptyDirectory()
{
    set directory = ##class(%File).NormalizeDirectory("get-log-files-empty-" _ $job, $$$FileTempDir)
    do ##class(%File).RemoveDirectoryTree(directory)
    $$$ThrowOnError(##class(%File).CreateDirectoryChain(directory))

    set files = ##class(%IPM.Test.Utils).GetLogFilesInDir(directory)
    do $$$AssertEquals($listlength(files.%Get("txt")), 0, "No .txt files are returned")
    do $$$AssertEquals($listlength(files.%Get("jsonl")), 0, "No .jsonl files are returned")

    do ##class(%File).RemoveDirectoryTree(directory)
}

/// Creates a file at the specified path.
/// @Argument filename	Path of the file to create.
ClassMethod WriteFile(filename As %String) [ Internal, Private ]
{
    set stream = ##class(%Stream.FileCharacter).%New()
    set stream.Filename = filename
    $$$ThrowOnError(stream.Write("log"))
    $$$ThrowOnError(stream.%Save())
}

}
