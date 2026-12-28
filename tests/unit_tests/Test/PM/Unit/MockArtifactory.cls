/// Stands in for an Artifactory server by answering requests from <property>Responses</property>.
Class Test.PM.Unit.MockArtifactory Extends %IPM.Utils.Artifactory
{

/// Keyed by request path: <code>{"status": 200, "body": "...", "filename": "..."}</code>. Any other path answers 404.
Property Responses As %DynamicObject;

/// Each request sent, as <code>{"method", "path", "params", "authorization", "username", "body", "readRawMode"}</code>.
Property Requests As %DynamicArray;

Method %OnNew() As %Status [ Private, ServerOnly = 1 ]
{
    set ..Server = "artifactory.example.com"
    set ..Responses = {}
    set ..Requests = []
    return $$$OK
}

Method Send(
	httpRequest As %Net.HttpRequest,
	method As %String,
	path As %String) As %Net.HttpResponse
{
    do httpRequest.EntityBody.Rewind()
    do ..Requests.%Push({
        "method": (method),
        "path": (path),
        "params": (httpRequest.ReturnParams()),
        "authorization": (httpRequest.GetHeader("Authorization")),
        "username": (httpRequest.Username),
        "body": (httpRequest.EntityBody.Read()),
        "readRawMode": (httpRequest.ReadRawMode)
    })

    set canned = ..Responses.%Get(path)
    if (canned = "") {
        set canned = {"status": 404, "body": "Not Found"}
    }
    set httpResponse = ##class(%Net.HttpResponse).%New()
    set httpResponse.StatusCode = canned.status
    set httpResponse.Data = ##class(%Stream.TmpBinary).%New()
    do httpResponse.Data.Write(canned.body)
    do httpResponse.Data.Rewind()
    if (canned.filename '= "") {
        do httpResponse.SetHeader("X-ARTIFACTORY-FILENAME", canned.filename)
    }
    return httpResponse
}

}
