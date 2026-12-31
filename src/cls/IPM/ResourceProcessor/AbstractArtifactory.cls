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

/// Whether this resource has already been placed during the current run.
Property Placed As %Boolean [ InitialExpression = 0, Internal ];

/// Places a test-scoped resource before the Test phase if Activate has not placed it in this run.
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

/// Returns the folder an exported package bundles the artifact in, /&lt;module root&gt;/&lt;resource name&gt;/.
/// Downloads never go there, so it exists only in a module installed from a package.
Method GetBundleDirectory() As %String [ Internal ]
{
    return ##class(%File).NormalizeDirectory(..ResourceReference.Module.Root_..ResourceReference.Name)
}

/// Downloads the artifact into a new temporary folder and returns the downloaded file's path,
/// or "" if developer mode skips the download. The caller removes the folder with <method>RemoveDownload</method>.
Method Download(ByRef params) As %String [ Internal ]
{
    set developerMode = $get(params("DeveloperMode"), ..ResourceReference.Module.DeveloperMode)
    return ..GetClient(.params).Download(..Filter, developerMode, $get(params("Verbose"), 0))
}

/// Removes the temporary folder of a file <method>Download</method> returned.
ClassMethod RemoveDownload(downloadedFile As %String) [ Internal ]
{
    if (downloadedFile '= "") {
        // A temporary folder left behind is harmless, so a failed removal is not an error.
        do ##class(%File).RemoveDirectoryTree(##class(%File).GetDirectory(downloadedFile))
    }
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
