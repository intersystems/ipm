Class Test.PM.Unit.Artifactory Extends %UnitTest.TestCase
{

/// A file served with a text Content-Type keeps its bytes, including non-ASCII ones.
Method TestRetrieveArtifactKeepsBytes()
{
    set client = ##class(Test.PM.Unit.MockArtifactory).%New()
    set body = "{""name"": ""Mar"_$char(239,191,189)_"a""}"
    do client.Responses.%Set("artifactory/generic-local/sample/1.0.0/sample.json", {"status": 200, "body": (body), "filename": "sample.json"})
    set downloadDirectory = ##class(%IPM.Utils.File).CreateTempDirectory()
    try {
        set localPath = client.RetrieveArtifact("artifactory/generic-local/sample/1.0.0/sample.json", downloadDirectory)
        do $$$AssertEquals(client.Requests.%Get(0).readRawMode, 1, "Response body read without charset translation")
        set stream = ##class(%Stream.FileBinary).%New()
        do $$$AssertStatusOK(stream.LinkToFile(localPath))
        do $$$AssertEquals(stream.Read(), body, "Saved file has the served bytes")
    } catch ex {
        do $$$AssertStatusOK(ex.AsStatus(), "An exception occurred in TestRetrieveArtifactKeepsBytes.")
    }
    do ##class(%File).RemoveDirectoryTree(downloadDirectory)
}

Method TestParseAnonymousFilter()
{
    set filter = {"repo": "generic-local", "name": {"$match": "my-ui-1.2.*"}, "path": "my-ui/-", "type": "file", "@commit.branch": {"$eq": "main"}}
    set criteria = ##class(%IPM.Utils.Artifactory).ParseAnonymousFilter(filter.%ToJSON())
    do $$$AssertEquals(criteria.repo, "generic-local")
    do $$$AssertEquals(criteria.name.value, "my-ui-1.2.*")
    do $$$AssertEquals(criteria.name.isPattern, 1)
    do $$$AssertEquals(criteria.path.value, "my-ui/-")
    do $$$AssertEquals(criteria.path.isPattern, 0)
    do $$$AssertEquals(criteria.properties.%Get("commit.branch"), "main")
}

Method TestParseAnonymousFilterUnsupported()
{
    for filter = "{""$or"": [{""name"": ""a""}, {""name"": ""b""}]}",
                 "{""name"": {""$gt"": ""a""}}",
                 "{""name"": {""$eq"": ""a"", ""$ne"": ""b""}}",
                 "{""repo"": {""$match"": ""generic-*""}, ""name"": ""a""}",
                 "{""@commit.branch"": {""$match"": ""feature/*""}}",
                 "{""type"": ""folder"", ""name"": ""a""}",
                 "{""size"": 10, ""name"": ""a""}",
                 "{""repo"": ""generic-local""}",
                 "" {
        try {
            do ##class(%IPM.Utils.Artifactory).ParseAnonymousFilter(filter)
            do $$$AssertFailure("No error for filter: "_filter)
        } catch ex {
            do $$$AssertTrue(ex.DisplayString() [ "ERROR #5001", "Error for filter: "_filter)
        }
    }
}

Method TestWildcardMatch()
{
    do $$$AssertTrue(##class(%IPM.Utils.Artifactory).WildcardMatch("my-ui-1.2.3-456.tgz", "my-ui-1.2.3-*.tgz"))
    do $$$AssertTrue(##class(%IPM.Utils.Artifactory).WildcardMatch("my-ui-1.2.3.tgz", "my-ui-1.2.?.tgz"))
    do $$$AssertNotTrue(##class(%IPM.Utils.Artifactory).WildcardMatch("my-ui-1.2.3.tgz", "my-ui-1.2.?"))
    do $$$AssertNotTrue(##class(%IPM.Utils.Artifactory).WildcardMatch("my-ui-1x2x3.tgz", "my-ui-1.2.3.tgz"))
    do $$$AssertNotTrue(##class(%IPM.Utils.Artifactory).WildcardMatch("other-my-ui-1.tgz", "my-ui-*"))
}

Method TestSelectNewestArtifact()
{
    set results = [
        {"repo": "generic-local", "path": "/my-ui/-/my-ui-1.2.3-100.tgz", "lastUpdated": "2026-01-01T10:00:00.000Z", "properties": {"commit.branch": ["main"]}},
        {"repo": "generic-local", "path": "/my-ui/-/my-ui-1.2.3-102.tgz", "lastUpdated": "2026-01-03T10:00:00.000Z", "properties": {"commit.branch": ["main"]}},
        {"repo": "generic-local", "path": "/my-ui/-/my-ui-1.2.3-101.tgz", "lastUpdated": "2026-01-02T10:00:00.000Z", "properties": {"commit.branch": ["main"]}},
        {"repo": "generic-local", "path": "/my-ui/-/my-ui-1.2.3-103.tgz", "lastUpdated": "2026-01-04T10:00:00.000Z", "properties": {"commit.branch": ["feature"]}},
        {"repo": "generic-local", "path": "/my-ui/-/my-ui-1.2.3-104.tgz", "lastUpdated": "2026-01-05T10:00:00.000Z"},
        {"repo": "other-local", "path": "/my-ui/-/my-ui-1.2.3-105.tgz", "lastUpdated": "2026-01-06T10:00:00.000Z", "properties": {"commit.branch": ["main"]}},
        {"repo": "generic-local", "path": "/my-ui/-/my-ui-1.3.0-106.tgz", "lastUpdated": "2026-01-07T10:00:00.000Z", "properties": {"commit.branch": ["main"]}}
    ]
    set filter = {"repo": "generic-local", "name": {"$match": "my-ui-1.2.3-*"}, "@commit.branch": "main"}
    set criteria = ##class(%IPM.Utils.Artifactory).ParseAnonymousFilter(filter.%ToJSON())
    do $$$AssertEquals(##class(%IPM.Utils.Artifactory).SelectNewestArtifact(results, criteria).path, "artifactory/generic-local/my-ui/-/my-ui-1.2.3-102.tgz")

    set filter = {"name": "my-ui-1.2.3-100.tgz", "path": "my-ui/-"}
    set criteria = ##class(%IPM.Utils.Artifactory).ParseAnonymousFilter(filter.%ToJSON())
    do $$$AssertEquals(##class(%IPM.Utils.Artifactory).SelectNewestArtifact(results, criteria).path, "artifactory/generic-local/my-ui/-/my-ui-1.2.3-100.tgz")

    set filter = {"name": {"$match": "my-ui-*"}, "@commit.branch": "release"}
    set criteria = ##class(%IPM.Utils.Artifactory).ParseAnonymousFilter(filter.%ToJSON())
    do $$$AssertEquals(##class(%IPM.Utils.Artifactory).SelectNewestArtifact(results, criteria), "")

    set rootResults = [{"repo": "generic-local", "path": "/my-ui.tgz", "lastUpdated": "2026-01-01T10:00:00.000Z"}]
    set filter = {"name": "my-ui.tgz", "path": "."}
    set criteria = ##class(%IPM.Utils.Artifactory).ParseAnonymousFilter(filter.%ToJSON())
    set artifact = ##class(%IPM.Utils.Artifactory).SelectNewestArtifact(rootResults, criteria)
    do $$$AssertEquals(artifact.path, "artifactory/generic-local/my-ui.tgz")
}

Method TestApplyParams()
{
    // As read from the environment
    set client = ##class(%IPM.Utils.Artifactory).%New()
    set client.Server = "env.example.com"
    set client.BearerToken = "env-token"

    set params("Artifactory", "Server") = "params.example.com"
    set params("Artifactory", "Port") = "8443"
    set params("Artifactory", "APIURL") = "artifactory/api/search/aql"
    do client.ApplyParams(.params)
    do $$$AssertEquals(client.Server, "params.example.com")
    do $$$AssertEquals(client.Port, "8443")
    do $$$AssertEquals(client.AqlURL, "/artifactory/api/search/aql")
    do $$$AssertEquals(client.BearerToken, "env-token", "A setting the params leave out keeps its environment value")

    kill params
    set params("Artifactory", "Token") = "params-token"
    set params("Artifactory", "Username") = "user"
    set params("Artifactory", "Password") = "secret"
    do client.ApplyParams(.params)
    do $$$AssertEquals(client.BearerToken, "params-token")
    do $$$AssertEquals(client.Username, "user")
    do $$$AssertEquals(client.Password, "secret")
    do $$$AssertEquals(client.Server, "params.example.com")
}

}
