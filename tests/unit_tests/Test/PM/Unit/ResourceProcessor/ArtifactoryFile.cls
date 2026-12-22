Class Test.PM.Unit.ResourceProcessor.ArtifactoryFile Extends %UnitTest.TestCase
{

Parameter CONTENT = "hello";

/// sha256 of <parameter>CONTENT</parameter>
Parameter SHA256 = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824";

Parameter FILTER = "{""repo"": ""generic-local"", ""path"": ""my-module/sample/1.0.0"", ""name"": ""sample.json""}";

/// A scratch directory, emptied around each test.
Property Root As %String(MAXLEN = "");

Method OnBeforeOneTest(testname As %String) As %Status
{
    set ..Root = ##class(%File).NormalizeDirectory(##class(%File).GetDirectory(##class(%File).TempFilename())_"artifactory-file-"_$job)
    do ##class(%File).RemoveDirectoryTree(..Root)
    return ##class(%IPM.Utils.File).CreateDirectoryChain(..Root)
}

Method OnAfterOneTest(testname As %String) As %Status
{
    do ##class(%File).RemoveDirectoryTree(..Root)
    return $$$OK
}

Method TestAnonymousSearch()
{
    set installFile = ..Root_"installed/nested/sample.json"
    set processor = ..NewProcessor(..Root_"module/", installFile)
    do ..ServeFile(processor.Client)

    do $$$AssertStatusOK(processor.OnAfterPhase("Activate", .params))
    do $$$AssertEquals(..ReadFile(installFile), ..#CONTENT)
    do $$$AssertEquals(..ReadFile(..Root_"module/.testdata/sample/sample.json"), ..#CONTENT)

    set search = processor.Client.Requests.%Get(0)
    do $$$AssertEquals(search.path, "/artifactory/api/search/artifact")
    do $$$AssertTrue(search.params [ "name=sample.json", "Searched by name: "_search.params)
    do $$$AssertEquals(search.authorization, "")
}

Method TestAuthenticatedSearch()
{
    set installFile = ..Root_"installed/sample.json"
    set processor = ..NewProcessor(..Root_"module/", installFile)
    set processor.Client.BearerToken = "secret"
    set results = {"results": [{"repo": "generic-local", "path": "my-module/sample/1.0.0", "name": "sample.json", "sha256": (..#SHA256)}]}
    do processor.Client.Responses.%Set("/artifactory/api/search/aql", {"status": 200, "body": (results.%ToJSON())})
    do ..ServeFile(processor.Client)

    do $$$AssertStatusOK(processor.OnAfterPhase("Activate", .params))
    do $$$AssertEquals(..ReadFile(installFile), ..#CONTENT)

    set search = processor.Client.Requests.%Get(0)
    do $$$AssertEquals(search.method, "POST")
    do $$$AssertEquals(search.path, "/artifactory/api/search/aql")
    do $$$AssertEquals(search.authorization, "Bearer secret")
    do $$$AssertTrue(search.body [ """sha256""", "AQL query includes sha256: "_search.body)
}

Method TestChecksumMismatch()
{
    set installFile = ..Root_"installed/sample.json"
    set processor = ..NewProcessor(..Root_"module/", installFile)
    do ..ServeFile(processor.Client, "0000")
    set sc = processor.OnAfterPhase("Activate", .params)
    do $$$AssertStatusNotOK(sc)
    do $$$AssertTrue($system.Status.GetErrorText(sc) [ "Checksum", "Error names the checksum: "_$system.Status.GetErrorText(sc))
    do $$$AssertNotTrue(##class(%File).Exists(installFile))
    do $$$AssertNotTrue(##class(%File).DirectoryExists(..Root_"module/.testdata/sample/"))

    // In developer mode the mismatch is a warning and nothing is placed.
    set processor = ..NewProcessor(..Root_"module/", installFile, 1)
    do ..ServeFile(processor.Client, "0000")
    do $$$AssertStatusOK(processor.OnAfterPhase("Activate", .params))
    do $$$AssertNotTrue(##class(%File).Exists(installFile))
}

/// -DArtifactory.* modifiers reach the client, so no environment variable is needed.
Method TestServerFromParams()
{
    set installFile = ..Root_"installed/sample.json"
    set processor = ..NewProcessor(..Root_"module/", installFile)
    set processor.Client.Server = ""
    do ..ServeFile(processor.Client)
    set params("Artifactory", "Server") = "params.example.com"
    do $$$AssertStatusOK(processor.OnAfterPhase("Activate", .params))
    do $$$AssertEquals(processor.Client.Server, "params.example.com")
    do $$$AssertEquals(..ReadFile(installFile), ..#CONTENT)
}

Method TestMissingInstallFile()
{
    set processor = ..NewProcessor(..Root_"module/", "")
    set sc = processor.OnBeforePhase("Validate", .params)
    do $$$AssertStatusNotOK(sc)
    do $$$AssertTrue($system.Status.GetErrorText(sc) [ "InstallFile", "Error names InstallFile: "_$system.Status.GetErrorText(sc))
}

Method TestExportPath()
{
    set processor = ..NewProcessor(..Root_"module/", ..Root_"installed/sample.json")
    do ..ServeFile(processor.Client)
    set params("ModuleExportPath") = ..Root_"export/.testdata/sample"
    do $$$AssertStatusOK(processor.OnExportItem(..Root_"export/", "/.testdata/sample", , .params, .itemHandled))
    do $$$AssertTrue(itemHandled)
    do $$$AssertEquals(..ReadFile(..Root_"export/.testdata/sample/sample.json"), ..#CONTENT)

    // Installing the exported package places the bundled file without a download.
    kill params
    set installFile = ..Root_"installed/sample.json"
    set installer = ..NewProcessor(..Root_"export/", installFile)
    do $$$AssertStatusOK(installer.OnAfterPhase("Activate", .params))
    do $$$AssertEquals(..ReadFile(installFile), ..#CONTENT)
    do $$$AssertEquals(installer.Client.Requests.%Size(), 0)
}

/// As after <code>load -dev</code> then <code>test -only</code>: Activate never ran, so the Test phase places the file.
Method TestTestScopePlacedBeforeTest()
{
    set installFile = ..Root_"installed/sample.json"
    set processor = ..NewProcessor(..Root_"module/", installFile, , "test")
    do ..ServeFile(processor.Client)
    do $$$AssertStatusOK(processor.OnBeforePhase("Test", .params))
    do $$$AssertEquals(..ReadFile(installFile), ..#CONTENT)
}

/// As in <code>test</code> without <code>-only</code>: Activate placed the file, so the Test phase does not place it again.
Method TestTestScopePlacedOnce()
{
    set installFile = ..Root_"installed/sample.json"
    set processor = ..NewProcessor(..Root_"module/", installFile, , "test")
    do ..ServeFile(processor.Client)
    do $$$AssertStatusOK(processor.OnAfterPhase("Activate", .params))
    do $$$AssertTrue(##class(%File).Delete(installFile))
    do $$$AssertStatusOK(processor.OnBeforePhase("Test", .params))
    do $$$AssertNotTrue(##class(%File).Exists(installFile))
    do $$$AssertEquals(processor.Client.Requests.%Size(), 2)
}

Method TestUnscopedNotPlacedBeforeTest()
{
    set installFile = ..Root_"installed/sample.json"
    set processor = ..NewProcessor(..Root_"module/", installFile)
    do ..ServeFile(processor.Client)
    do $$$AssertStatusOK(processor.OnBeforePhase("Test", .params))
    do $$$AssertNotTrue(##class(%File).Exists(installFile))
    do $$$AssertEquals(processor.Client.Requests.%Size(), 0)
}

Method NewProcessor(
	root As %String,
	installFile As %String,
	developerMode As %Boolean = 0,
	scope As %String = "") As %IPM.ResourceProcessor.ArtifactoryFile
{
    set module = ##class(%IPM.Storage.Module).%New()
    set module.Name = "artifactory-file-test"
    set module.Root = root
    set module.DeveloperMode = developerMode
    set resource = ##class(%IPM.Storage.ResourceReference).%New()
    set resource.Name = "/.testdata/sample"
    set resource.Scope = scope
    set resource.Module = module
    if (installFile '= "") {
        do resource.Attributes.SetAt(installFile, "InstallFile")
    }
    do resource.Attributes.SetAt(..#FILTER, "Filter")
    set processor = ##class(%IPM.ResourceProcessor.ArtifactoryFile).%New(resource)
    set processor.Client = ##class(Test.PM.Unit.MockArtifactory).%New()
    return processor
}

/// Makes the mock answer an anonymous search for the file, reporting <var>sha256</var> (by default the file's own), and the file's download.
Method ServeFile(
	mock As Test.PM.Unit.MockArtifactory,
	sha256 As %String = "")
{
    if (sha256 = "") {
        set sha256 = ..#SHA256
    }
    set results = {"results": [{"repo": "generic-local", "path": "/my-module/sample/1.0.0/sample.json", "lastUpdated": "2026-01-01T10:00:00.000Z", "checksums": {"sha256": (sha256)}}]}
    do mock.Responses.%Set("/artifactory/api/search/artifact", {"status": 200, "body": (results.%ToJSON())})
    do mock.Responses.%Set("artifactory/generic-local/my-module/sample/1.0.0/sample.json", {"status": 200, "body": (..#CONTENT), "filename": "sample.json"})
}

ClassMethod ReadFile(path As %String) As %String
{
    if '##class(%File).Exists(path) {
        return "<missing "_path_">"
    }
    set stream = ##class(%Stream.FileBinary).%New()
    $$$ThrowOnError(stream.LinkToFile(path))
    return stream.Read()
}

}
