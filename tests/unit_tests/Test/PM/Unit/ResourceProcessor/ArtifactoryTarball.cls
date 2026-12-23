Class Test.PM.Unit.ResourceProcessor.ArtifactoryTarball Extends %UnitTest.TestCase
{

/// A scratch directory, emptied around each test.
Property Root As %String(MAXLEN = "");

Method OnBeforeOneTest(testname As %String) As %Status
{
    set ..Root = ##class(%File).NormalizeDirectory(##class(%File).GetDirectory(##class(%File).TempFilename())_"artifactory-tarball-"_$job)
    do ##class(%File).RemoveDirectoryTree(..Root)
    $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(..Root_"module/.testdata/folder/"))
    do ..WriteFile(..Root_"module/.testdata/folder/data.txt", "bundled")
    $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(..Root_"installed/"))
    do ..WriteFile(..Root_"installed/other.txt", "other")
    return $$$OK
}

Method OnAfterOneTest(testname As %String) As %Status
{
    do ##class(%File).RemoveDirectoryTree(..Root)
    return $$$OK
}

/// By default the bundled artifact replaces the install directory, deleting the other files there.
Method TestReplacesInstallDirectory()
{
    set processor = ..NewProcessor()
    do $$$AssertStatusOK(processor.OnAfterPhase("Activate", .params))
    do $$$AssertTrue(##class(%File).Exists(..Root_"installed/data.txt"), "Placed the bundled file")
    do $$$AssertNotTrue(##class(%File).Exists(..Root_"installed/other.txt"), "Deleted the other file")
    do $$$AssertEquals(processor.Client.Requests.%Size(), 0)
}

/// With Overlay the bundled artifact is added to the install directory.
Method TestOverlay()
{
    set processor = ..NewProcessor(1)
    do $$$AssertStatusOK(processor.OnAfterPhase("Activate", .params))
    do $$$AssertTrue(##class(%File).Exists(..Root_"installed/data.txt"), "Placed the bundled file")
    do $$$AssertTrue(##class(%File).Exists(..Root_"installed/other.txt"), "Kept the other file")
}

Method NewProcessor(overlay As %Boolean = "") As %IPM.ResourceProcessor.ArtifactoryTarball
{
    set module = ##class(%IPM.Storage.Module).%New()
    set module.Name = "artifactory-tarball-test"
    set module.Root = ..Root_"module/"
    set resource = ##class(%IPM.Storage.ResourceReference).%New()
    set resource.Name = "/.testdata/folder"
    set resource.Module = module
    do resource.Attributes.SetAt(..Root_"installed/", "InstallDirectory")
    do resource.Attributes.SetAt("{""repo"": ""generic-local"", ""name"": ""folder.tgz""}", "Filter")
    if (overlay '= "") {
        do resource.Attributes.SetAt(overlay, "Overlay")
    }
    set processor = ##class(%IPM.ResourceProcessor.ArtifactoryTarball).%New(resource)
    set processor.Client = ##class(Test.PM.Unit.MockArtifactory).%New()
    return processor
}

ClassMethod WriteFile(
	path As %String,
	content As %String)
{
    set stream = ##class(%Stream.FileBinary).%New()
    $$$ThrowOnError(stream.LinkToFile(path))
    do stream.Write(content)
    $$$ThrowOnError(stream.%Save())
}

}
