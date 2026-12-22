/// Superclass for the resource processors that place an artifact from JFrog Artifactory:
/// <class>%IPM.ResourceProcessor.ArtifactoryTarball</class> and <class>%IPM.ResourceProcessor.ArtifactoryFile</class>. <br />
/// A resource with <code>Scope="test"</code> is also placed before the Test phase if Activate has not placed it in this run,
/// so <code>&lt;module&gt; test -only</code> after <code>load -dev</code> has its data.
Class %IPM.ResourceProcessor.AbstractArtifactory Extends %IPM.ResourceProcessor.Abstract [ Abstract ]
{

/// As JSON, the contents of the filter to be used in the items.find() query in JFrog Artifactory
/// For more details on specific values, visit <a href="https://jfrog.com/help/r/jfrog-artifactory-documentation/artifactory-query-language" target="_blank">JFrog AQL Documentation</a>
/// Without credentials, the filter may only use <code>repo</code>, <code>name</code>, <code>path</code>,
/// <code>type</code> and <code>@property</code> keys, with <code>$eq</code> (or <code>$match</code> for name and path), and must set a name or a property.
Property Filter As %String(MAXLEN = "");

/// Finds and downloads the artifact. Unit tests replace it with a mock.
Property Client As %IPM.Utils.Artifactory [ Internal ];

/// Set once Activate has run for this resource in this run.
Property Placed As %Boolean [ InitialExpression = 0, Internal ];

Method OnBeforePhase(
	phase As %String,
	ByRef params) As %Status
{
    set sc = ##super(phase, .params)
    if $$$ISERR(sc) {
        quit sc
    }
    if (phase = "Test") && ($zconvert(..ResourceReference.Scope, "L") = "test") && '..Placed {
        set sc = ..OnAfterPhase("Activate", .params)
    }
    quit sc
}

/// Returns the client, with the settings <var>params</var> gives from <code>-DArtifactory.*</code> modifiers.
Method GetClient(ByRef params) As %IPM.Utils.Artifactory [ Internal ]
{
    if '$isobject(..Client) {
        set ..Client = ##class(%IPM.Utils.Artifactory).%New()
    }
    do ..Client.ApplyParams(.params)
    return ..Client
}

}
