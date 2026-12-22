Include (%IPM.Common, %IPM.Formatting)

/// Finds and downloads artifacts from JFrog Artifactory for the <class>%IPM.ResourceProcessor.ArtifactoryTarball</class>
/// and <class>%IPM.ResourceProcessor.ArtifactoryFile</class> resource processors. <br />
/// Each setting comes from the command's <code>-DArtifactory.*</code> modifier if given, and otherwise from its environment variable:
/// <table>
/// <tr><th>Modifier</th><th>Environment variable</th></tr>
/// <tr><td><code>-DArtifactory.Server</code></td><td><code>ARTI_SERVER</code></td></tr>
/// <tr><td><code>-DArtifactory.Port</code></td><td><code>ARTI_PORT</code></td></tr>
/// <tr><td><code>-DArtifactory.APIURL</code></td><td><code>ARTI_AQL_URL</code></td></tr>
/// <tr><td><code>-DArtifactory.Username</code></td><td><code>ARTI_USERNAME</code></td></tr>
/// <tr><td><code>-DArtifactory.Password</code></td><td><code>ARTI_PASSWORD</code></td></tr>
/// <tr><td><code>-DArtifactory.Token</code></td><td><code>ARTI_TOKEN</code></td></tr>
/// </table>
/// A namespace keeps modifiers across commands with <code>default-modifiers -set -DArtifactory.Server=artifactory.example.com</code>.
/// With credentials, artifacts are found with AQL. Without them, the artifact and property search APIs are used.
Class %IPM.Utils.Artifactory Extends %RegisteredObject
{

Property Server As %String(MAXLEN = "");

/// %Net.HttpRequest uses 443 when the port is empty
Property Port As %String;

Property AqlURL As %String(MAXLEN = "") [ InitialExpression = "/artifactory/api/search/aql" ];

Property Username As %String(MAXLEN = "");

Property Password As %String(MAXLEN = "");

/// Token auth takes priority over basic auth.
Property BearerToken As %String(MAXLEN = "");

Method %OnNew() As %Status [ Private, ServerOnly = 1 ]
{
    set ..Server = $system.Util.GetEnviron("ARTI_SERVER")
    set ..Port = $system.Util.GetEnviron("ARTI_PORT")
    set aqlURL = $system.Util.GetEnviron("ARTI_AQL_URL")
    if (aqlURL '= "") {
        set ..AqlURL = aqlURL
    }
    set ..Username = $system.Util.GetEnviron("ARTI_USERNAME")
    set ..Password = $system.Util.GetEnviron("ARTI_PASSWORD")
    set ..BearerToken = $system.Util.GetEnviron("ARTI_TOKEN")
    return $$$OK
}

/// Replaces each setting given in <code>params("Artifactory", &lt;name&gt;)</code>, as set by <code>-DArtifactory.&lt;name&gt;</code>.
Method ApplyParams(ByRef params)
{
    for name = "Server", "Port", "Username", "Password" {
        set value = $get(params("Artifactory", name))
        if (value '= "") {
            set $property($this, name) = value
        }
    }
    set token = $get(params("Artifactory", "Token"))
    if (token '= "") {
        set ..BearerToken = token
    }
    set aqlURL = $get(params("Artifactory", "APIURL"))
    if (aqlURL '= "") {
        set ..AqlURL = $select($extract(aqlURL) = "/": "", 1: "/")_aqlURL
    }
}

Method HasCredentials() As %Boolean
{
    return (..BearerToken '= "") || ((..Username '= "") && (..Password '= ""))
}

/// Downloads the most recently updated artifact matching <var>filter</var> into a temporary folder named for <var>resourceName</var>
/// and returns the downloaded file's path. <br />
/// In developer mode, a missing server, a failed anonymous download or a failed checksum is a warning and this returns "". <br />
/// If <var>verifyChecksum</var> is set, the file is downloaded again even if the temporary folder already holds it,
/// and it must match the sha256 the search returned.
Method Download(
	filter As %String,
	resourceName As %String,
	developerMode As %Boolean,
	verbose As %Boolean = 0,
	verifyChecksum As %Boolean = 0) As %String
{
    if (..Server = "") {
        if (developerMode) {
            write !, $$$FormattedLine($$$Yellow, "WARNING: No Artifactory server is set with -DArtifactory.Server or ARTI_SERVER, skipping downloading artifact.")
            return ""
        }
        $$$ThrowStatus($$$ERROR($$$GeneralError,"Set the Artifactory server with -DArtifactory.Server or ARTI_SERVER to download an artifact"))
    }
    if (verbose) {
        write !, "Start retrieving artifact..."
    }

    set tempFile = ##class(%File).TempFilename(,,.errorCode)
    if (errorCode < 0) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "Unable to create temporary directory, system error code: "_errorCode))
    }
    // In Windows: C:\Windows\TEMP\GZGWGAs0
    // In Unix: /tmp/filJeBjAr
    set osTempDir = $piece(tempFile,$$$SLASH,1,*-1)

    // A subdir for the resource identified by its Name, e.g.: /tmp/ui/hs-app-hub/package/
    // SubDirectoryName does normalization as well
    set downloadDirectory = ##class(%File).SubDirectoryName(osTempDir, resourceName, 1)

    if (..HasCredentials()) {
        set artifact = ..SearchAQL(filter, verbose, verifyChecksum)
        set localPath = ..RetrieveArtifact(artifact.path, downloadDirectory, verbose, verifyChecksum)
    } else {
        try {
            set artifact = ..SearchAnonymous(filter, verbose)
            set localPath = ..RetrieveArtifact(artifact.path, downloadDirectory, verbose, verifyChecksum)
        } catch ex {
            if ('developerMode) {
                throw ex
            }
            write !, $$$FormattedLine($$$Yellow, "WARNING: Anonymous download failed, skipping downloading artifact: "_ex.DisplayString())
            return ""
        }
    }

    if (verifyChecksum) {
        set actual = ..FileSHA256(localPath)
        if ($zconvert(artifact.sha256, "L") '= actual) {
            do ##class(%File).Delete(localPath)
            set message = $$$FormatText("Checksum of %1 is %2, but Artifactory reported %3", artifact.path, actual, $select(artifact.sha256 = "": "no sha256", 1: artifact.sha256))
            if ('developerMode) {
                $$$ThrowStatus($$$ERROR($$$GeneralError, message))
            }
            write !, $$$FormattedLine($$$Yellow, "WARNING: "_message_", skipping downloading artifact.")
            return ""
        }
        if (verbose) {
            write !, "Checksum verified: "_actual
        }
    }
    return localPath
}

/// Returns the most recently updated artifact matching the AQL <var>filter</var>, as
/// <code>{"path": "artifactory/&lt;repo&gt;/&lt;path&gt;/&lt;name&gt;", "sha256": "..."}</code>. <br />
/// The sha256 is only requested if <var>includeChecksum</var> is set. <br />
/// Errors if no valid artifact is found.
Method SearchAQL(
	filter As %String,
	verbose As %Boolean = 0,
	includeChecksum As %Boolean = 0) As %DynamicObject
{
    set httpRequest = ..NewRequest()
    if (..BearerToken '= "") {
        do httpRequest.SetHeader("Authorization", "Bearer "_..BearerToken)
        if (verbose) {
            write !, "Using token auth in HTTP request"
        }
    } else {
        set httpRequest.Username = ..Username
        set httpRequest.Password = ..Password
        if (verbose) {
            write !, "Using basic auth in HTTP request"
        }
    }

    set include = $select(includeChecksum: ".include(""repo"", ""path"", ""name"", ""updated"", ""sha256"")", 1: "")
    set sort = ".sort({""$desc"": [""updated""]})"
    set body = "items.find("_filter_")"_include_sort
    if (verbose) {
        // {}.%FromJSON(filter).%ToJSON() does not change the contents of the filter but does normalize its whitespace to make it easier for readability in verbose mode
        set body = "items.find("_{}.%FromJSON(filter).%ToJSON()_")"_include_sort
        write !, "Going to POST with the following query to retrieve info of qualified artifacts: "
        write !, body
    }
    do httpRequest.EntityBody.Write(body)
    do httpRequest.ContentTypeSet("text/plain")
    set httpResponse = ..Send(httpRequest, "POST", ..AqlURL)
    set responseData = httpResponse.Data
    set responseDataStr = responseData.Read(,.readStatus)
    $$$ThrowOnError(readStatus)
    $$$ThrowOnError(responseData.Rewind())
    if (httpResponse.StatusCode = 404) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "Artifact not found at the designated location. It could be due to the fact that resource being removed or incorrect server, port or POST url."))
    } elseif (httpResponse.StatusCode '= 200) {
        // Query syntax error will be a bad request and displayed here
        $$$ThrowStatus($$$ERROR($$$GeneralError, "The following error occurred while retrieving artifact info: " _ responseDataStr))
    }

    #dim results As %Library.DynamicArray
    set results = ##class(%Library.DynamicAbstractObject).%FromJSON(responseData).%Get("results")
    if (results.%Size() > 1) && (verbose) {
        write !, results.%Size()_" valid artifacts found matching the filtered criteria. Choosing the one most recently updated."
    }
    set result = results.%Get(0, "")
    if (result = "") {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "No valid artifact was found based on the query parameters"))
    }
    set artifact = {
        "path": ("artifactory/"_result.%Get("repo")_"/"_result.%Get("path")_"/"_result.%Get("name")),
        "sha256": (result.%Get("sha256"))
    }
    if (verbose) {
        write !, "Valid artifact found at: "_artifact.path
    }
    return artifact
}

/// Returns the most recently updated artifact matching the filter, as in <method>SearchAQL</method>, without authenticating. <br />
/// Artifactory denies AQL to anonymous users, so this uses the artifact (name) or property search instead. <br />
/// Errors if no valid artifact is found.
Method SearchAnonymous(
	filter As %String,
	verbose As %Boolean = 0) As %DynamicObject
{
    set criteria = ..ParseAnonymousFilter(filter)

    set httpRequest = ..NewRequest()
    do httpRequest.SetHeader("X-Result-Detail", "info, properties")
    if (criteria.repo '= "") {
        do httpRequest.SetParam("repos", criteria.repo)
    }
    if (criteria.name '= "") {
        set searchURL = "/artifactory/api/search/artifact"
        do httpRequest.SetParam("name", criteria.name.value)
    } else {
        set searchURL = "/artifactory/api/search/prop"
        set iterator = criteria.properties.%GetIterator()
        while iterator.%GetNext(.key, .value) {
            do httpRequest.SetParam(key, value)
        }
    }
    if (verbose) {
        write !, "No credentials provided. Going to search anonymously: "_searchURL_httpRequest.ReturnParams()
    }
    set httpResponse = ..Send(httpRequest, "GET", searchURL)

    set responseData = httpResponse.Data
    set responseDataStr = responseData.Read(,.readStatus)
    $$$ThrowOnError(readStatus)
    $$$ThrowOnError(responseData.Rewind())
    set statusCode = httpResponse.StatusCode
    if (statusCode = 401) || (statusCode = 403) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, $$$FormatText("Anonymous search was refused (HTTP %1); provide a token (-DArtifactory.Token or ARTI_TOKEN), or a username and password", statusCode)))
    } elseif (statusCode '= 200) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "The following error occurred while retrieving artifact info: " _ responseDataStr))
    }

    set results = ##class(%Library.DynamicAbstractObject).%FromJSON(responseData).%Get("results")
    if '$isobject(results) {
        set results = []
    }
    set artifact = ..SelectNewestArtifact(results, criteria)
    if (artifact = "") {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "No valid artifact was found based on the query parameters"))
    }
    if (verbose) {
        write !, "Valid artifact found at: "_artifact.path
    }
    return artifact
}

/// Converts an AQL filter into the criteria used by <method>SearchAnonymous</method>, e.g.
/// <example>
/// {"repo": "generic-local", "name": {"$match": "my-ui-1.2.*"}, "@commit.branch": "main"}
/// </example>
/// becomes
/// <example>
/// {"repo": "generic-local", "name": {"value": "my-ui-1.2.*", "isPattern": 1}, "properties": {"commit.branch": "main"}}
/// </example>
/// Errors if the filter uses anything that only AQL can evaluate.
ClassMethod ParseAnonymousFilter(filter As %String) As %DynamicObject [ Internal ]
{
    set criteria = {"repo": "", "properties": {}}
    set filterObject = $select(filter = "": {}, 1: {}.%FromJSON(filter))
    set iterator = filterObject.%GetIterator()
    while iterator.%GetNext(.key, .condition) {
        if (key = "repo") {
            set criteria.repo = ..ParseCondition(key, condition, 0)
        } elseif (key = "name") || (key = "path") {
            set value = ..ParseCondition(key, condition, 1, .isPattern)
            do criteria.%Set(key, {"value": (value), "isPattern": (isPattern)})
        } elseif (key = "type") {
            if (..ParseCondition(key, condition, 0) '= "file") {
                do ..ThrowUnsupportedFilter(key)
            }
        } elseif ($extract(key) = "@") {
            do criteria.properties.%Set($extract(key, 2, *), ..ParseCondition(key, condition, 0))
        } else {
            do ..ThrowUnsupportedFilter(key)
        }
    }
    if (criteria.name = "") && (criteria.properties.%Size() = 0) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "Without credentials, the filter must specify a name or a @property"))
    }
    return criteria
}

/// Returns the value of an AQL condition, which is either a plain value or a single
/// <code>$eq</code> (or, if allowMatch is set, <code>$match</code>) operator.
ClassMethod ParseCondition(
	key As %String,
	condition,
	allowMatch As %Boolean,
	Output isPattern As %Boolean) As %String [ Internal, Private ]
{
    set isPattern = 0
    if '$isobject(condition) {
        return condition
    }
    if 'condition.%IsA("%Library.DynamicObject") || (condition.%Size() '= 1) {
        do ..ThrowUnsupportedFilter(key)
    }
    set operator = condition.%GetIterator()
    do operator.%GetNext(.name, .value)
    if $isobject(value) {
        do ..ThrowUnsupportedFilter(key)
    }
    if (name = "$match") && allowMatch {
        set isPattern = 1
    } elseif (name '= "$eq") {
        do ..ThrowUnsupportedFilter(key)
    }
    return value
}

ClassMethod ThrowUnsupportedFilter(key As %String) [ Internal, Private ]
{
    $$$ThrowStatus($$$ERROR($$$GeneralError, $$$FormatText("Filter key %1 cannot be evaluated without credentials; provide a token (-DArtifactory.Token or ARTI_TOKEN), or a username and password, to use AQL", key)))
}

/// Returns the most recently updated search result that matches the criteria, as in <method>SearchAQL</method>,
/// or "" if none does. Results carry the <code>X-Result-Detail: info, properties</code> fields.
ClassMethod SelectNewestArtifact(
	results As %DynamicArray,
	criteria As %DynamicObject) As %DynamicObject [ Internal ]
{
    set artifact = ""
    set newestUpdated = ""
    set iterator = results.%GetIterator()
    while iterator.%GetNext(, .result) {
        // e.g. /my-ui/-/my-ui-1.2.3.tgz
        set fullPath = result.path
        set name = $piece(fullPath, "/", *)
        set folder = $piece(fullPath, "/", 2, *-1)
        if (criteria.repo '= "") && (result.repo '= criteria.repo) {
            continue
        }
        if '..MatchesCondition(name, criteria.name) || '..MatchesCondition($select(folder = "": ".", 1: folder), criteria.path) {
            continue
        }
        if '..HasProperties(result.properties, criteria.properties) {
            continue
        }
        if (artifact = "") || (result.lastUpdated ] newestUpdated) {
            set newestUpdated = result.lastUpdated
            set artifact = {
                "path": ("artifactory/"_result.repo_"/"_$select(folder = "": "", 1: folder_"/")_name),
                "sha256": ($select($isobject(result.checksums): result.checksums.sha256, 1: ""))
            }
        }
    }
    return artifact
}

ClassMethod MatchesCondition(
	value As %String,
	condition As %DynamicObject) As %Boolean [ Internal, Private ]
{
    if (condition = "") {
        return 1
    }
    if 'condition.isPattern {
        return (value = condition.value)
    }
    return ..WildcardMatch(value, condition.value)
}

ClassMethod HasProperties(
	actual As %DynamicObject,
	expected As %DynamicObject) As %Boolean [ Internal, Private ]
{
    set iterator = expected.%GetIterator()
    while iterator.%GetNext(.key, .expectedValue) {
        set values = $select($isobject(actual): actual.%Get(key), 1: "")
        if '$isobject(values) {
            return 0
        }
        set found = 0
        set valueIterator = values.%GetIterator()
        while 'found && valueIterator.%GetNext(, .value) {
            set found = (value = expectedValue)
        }
        if 'found {
            return 0
        }
    }
    return 1
}

/// Matches an AQL <code>$match</code> pattern, where * is any run of characters and ? is any one character.
ClassMethod WildcardMatch(
	value As %String,
	pattern As %String) As %Boolean [ Internal ]
{
    set regex = ""
    for i = 1:1:$length(pattern) {
        set char = $extract(pattern, i)
        if (char = "*") {
            set regex = regex_".*"
        } elseif (char = "?") {
            set regex = regex_"."
        } elseif (char?1AN) {
            set regex = regex_char
        } else {
            set regex = regex_"\"_char
        }
    }
    return $match(value, regex)
}

/// Downloads the artifact at <var>artifactPath</var> into <var>downloadDirectory</var> and returns the local file's path. <br />
/// A file already there is kept unless <var>replace</var> is set.
Method RetrieveArtifact(
	artifactPath As %String,
	downloadDirectory As %String,
	verbose As %Boolean = 0,
	replace As %Boolean = 0) As %String
{
    set httpRequest = ..NewRequest()
    if verbose {
        write !, "Start retrieving artifact at https://"_..Server_$select(..Port = "": "", 1: ":"_..Port)_"/"_artifactPath
    }
    set httpResponse = ..Send(httpRequest, "GET", artifactPath)

    set responseData = httpResponse.Data
    set responseDataStr = responseData.Read(,.readStatus)
    $$$ThrowOnError(readStatus)
    $$$ThrowOnError(responseData.Rewind())
    if (httpResponse.StatusCode = 404) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "Artifact does not exist at: " _ artifactPath))
    } elseif (httpResponse.StatusCode '= 200) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "The following error occurred while retrieving artifact: " _ responseDataStr))
    }

    set artifactName = httpResponse.GetHeader("X-ARTIFACTORY-FILENAME")
    if verbose {
        write !, "Found: " _ artifactName
    }

    if '##class(%File).DirectoryExists(downloadDirectory) {
        $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(downloadDirectory))
    }

    set localPath = ##class(%File).NormalizeFilename(artifactName, downloadDirectory)
    if replace || '##class(%File).Exists(localPath) {
        if verbose {
            write !, "Saving to " _ localPath
        }
        do ##class(%File).Delete(localPath)
        set stream = ##class(%Stream.FileBinary).%New()
        $$$ThrowOnError(stream.LinkToFile(localPath))
        $$$ThrowOnError(stream.CopyFromAndSave(responseData))
    }
    return localPath
}

/// Returns the lowercase hex sha256 of a file.
ClassMethod FileSHA256(path As %String) As %String [ Internal ]
{
    set stream = ##class(%Stream.FileBinary).%New()
    $$$ThrowOnError(stream.LinkToFile(path))
    set hash = $system.Encryption.SHAHashStream(256, stream, .sc)
    $$$ThrowOnError(sc)
    return $zconvert(##class(%xsd.hexBinary).LogicalToXSD(hash), "L")
}

/// Returns an HTTPS request to the Artifactory server.
Method NewRequest() As %Net.HttpRequest [ Internal ]
{
    set httpRequest = ##class(%Net.HttpRequest).%New()
    set httpRequest.Https = 1
    set httpRequest.SSLConfiguration = ##class(%IPM.Utils.Module).CreateAndGetSSLConfig()
    set httpRequest.Server = ..Server
    set httpRequest.Port = ..Port
    return httpRequest
}

/// Sends <var>httpRequest</var> and returns its response. Unit tests override this to stand in for Artifactory.
Method Send(
	httpRequest As %Net.HttpRequest,
	method As %String,
	path As %String) As %Net.HttpResponse [ Internal ]
{
    $$$ThrowOnError(httpRequest.Send(method, path))
    return httpRequest.HttpResponse
}

}
