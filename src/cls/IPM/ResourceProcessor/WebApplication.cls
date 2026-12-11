Include (%sySecurity, %occErrors, %occReference, %IPM.Formatting)

Class %IPM.ResourceProcessor.WebApplication Extends (%IPM.ResourceProcessor.Abstract, %XML.Adaptor) [ PropertyClass = %IPM.ResourceProcessor.PropertyParameters ]
{

/// Description of resource processor class (shown in UI)
Parameter DESCRIPTION As STRING = "Facilitates Web Application create/update/delete.";

/// Name of the web application.
Property Name As %String [ Calculated ];

Method NameGet() As %String
{
    set name = $get(..SecurityProperties("Name"), $get(..SecurityProperties("Url"), ""))
    if name = "" {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "Name is required for web applications"))
    }
    return name
}

/// Keeps track of all application properties
Property SecurityProperties As %RawString [ MultiDimensional ];

Method CopyAttributes() [ Private ]
{
    /*
     * Overridden to avoid needing a property in this class to correspond to each
     * attribute as the attribute list is just all non-private/transient properties
     * in Security.Applications.
     */

    // If NameSpace isn't specified, default to current namespace
    if ..ResourceReference.Attributes.GetAt("NameSpace") = "" {
        $$$ThrowOnError(..ResourceReference.Attributes.SetAt($namespace, "NameSpace"))
    }
    set key = ""
    while 1 {
        set value = ..ResourceReference.Attributes.GetNext(.key)
        if (key = "") {
            quit
        }
        set eval = ..%Evaluate(value)
        set ..SecurityProperties(key) = eval
    }
}

Method OnBeforePhase(
	pPhase As %String,
	ByRef pParams) As %Status
{
    /*
     * NOTE: Web app creation is done in OnBeforePhase so it happens before other
     * resource processors such as FileCopy run.
     */
    set sc = $$$OK
    try {
        $$$ThrowOnError(##super(pPhase,.pParams))

        set tVerbose = $get(pParams("Verbose"))

        if (pPhase = "Validate") {
            do ..WarnUnknownAttributes()
        } elseif ((pPhase = "Configure") || (pPhase = "Activate")) {
            // Create web application
            do ..CreateOrUpdateWebApp(tVerbose)
        } elseif ((pPhase = "Unconfigure") || (pPhase = "Clean")) {
            // Remove web application
            do ..DeleteWebApp(tVerbose)
        }
    } catch e {
        set sc = e.AsStatus()
    }
    quit sc
}

Method CreateOrUpdateWebApp(pVerbose As %Boolean = 0) [ Internal ]
{
    new $namespace
    set $namespace = "%SYS"

    merge properties = ..SecurityProperties

    if ##class(Security.Applications).Exists(..Name) {
        write:pVerbose !,"Updating Web Application ",..Name
        set sc = ##class(Security.Applications).Get(..Name,.oldProperties)
        $$$ThrowOnError(sc)

        kill changes
        set key = ""
        for {
            set key = $order(properties(key),1,value)
            quit:(key="")
            set oldValue = $get(oldProperties(key))
            if (value '= oldValue) {
                if (value = "") {
                    set value = "[missing]"
                }
                if (oldValue = "") {
                    set oldValue = "[missing]"
                }
                set changes($increment(changes)) = key_": "_oldValue_" -> "_value
            }
        }

        if $data(changes) {
            if (pVerbose) {
                for i=1:1:$get(changes) {
                    write !,changes(i)
                }
            }
            set sc = ##class(Security.Applications).Modify(..Name,.properties)
            $$$ThrowOnError(sc)
            write:pVerbose !,"Done."
        } else {
            write:pVerbose !,"No changes detected or made."
        }
    } else {
        write:pVerbose !,"Creating Web Application ",..Name
        set sc = ##class(Security.Applications).Create(..Name,.properties)
        if (pVerbose) {
            set key = ""
            for {
                set key = $order(properties(key),1,tValue)
                quit:key=""
                write !,key,": ",tValue
            }
        }
        $$$ThrowOnError(sc)
        write:pVerbose !,"Done."
    }
}

/// This removes an existing CSP application
Method DeleteWebApp(pVerbose As %Boolean = 0) [ Internal ]
{
    new $namespace
    set $namespace = "%SYS"
    if ##class(Security.Applications).Exists(..Name) {
        $$$ThrowOnError(##class(Security.Applications).Delete(..Name))
    }
}

/// Returns a unique name for this resource.
/// Default implementation, leaving <var>pUniqueName</var> undefined, reverts to default behavior.
/// An empty string indicates guaranteed uniqueness (useful for folders relative to module root)
Method OnGetUniqueName(Output pUniqueName)
{
    if (..Name '= "") {
        set pUniqueName = ..Name
    }
}

Method GetSourceControlInfo(Output pInfo As %IPM.ExtensionBase.SourceControl.ResourceInfo) As %Status
{
    set pInfo = ##class(%IPM.ExtensionBase.SourceControl.ResourceInfo).%New()
    if (..Name '= "") {
        set pInfo.SourceControlAware = 1
        set pInfo.ResourceType = "/CSP/"
        set pInfo.Prefix = ..Name
        set pInfo.RelativePath = ..ResourceReference.Name
        set pInfo.IsDirectory = 1
    }
    quit $$$OK
}

/// Returns the path relative to the module root for item <var>pItemName</var> within this resource.
Method OnItemRelativePath(pItemName As %String) As %String
{
    quit ..ResourceReference.Name_$piece(pItemName,..Name,2)
}

/// WebApplication resources are configuration-only and should not be exported as database items.
/// This method marks the resource as handled to prevent the default export logic from
/// attempting to export it using $$Export
Method OnExportItem(
	pFullExportPath As %String,
	pItemName As %String,
	ByRef pItemParams,
	ByRef pParams,
	Output pItemHandled As %Boolean = 0) As %Status
{
    set pItemHandled = 1
    quit $$$OK
}

/// Warns about every attribute that is not a Security.Applications property on this instance, because
/// Security.Applications.Create() and Modify() ignore it without an error. Only a warning, because a module
/// may set a property that older IRIS versions lack.
/// Skips Url and the resource element's own XML attributes, such as Scope, which module.xml import also copies into Attributes.
Method WarnUnknownAttributes() [ Private ]
{
    set keyList = ""
    set key = ""
    while 1 {
        do ..ResourceReference.Attributes.GetNext(.key)
        quit:key=""
        if (key '= "Url") && '##class(%IPM.Storage.ResourceReference).IsXMLAttribute(key) {
            set keyList = keyList _ $listbuild(key)
        }
    }
    set badKeyList = ..DoPropertiesExist(keyList)
    if ($listlength(badKeyList) > 0) {
        set msg = "WARNING: Ignoring attributes of resource "_..ResourceReference.Name_" that are not Security.Applications properties on this instance: "_$listtostring(badKeyList, ", ")
        write !, $$$FormattedLine($$$Yellow, msg)
    }
}

/// Check if the provided properties exist in Security.Applications.
/// Returns a list of properties that do not exist.
ClassMethod DoPropertiesExist(pPropList As %Library.List) As %Library.List [ Internal, Private ]
{
    new $namespace
    set $namespace = "%SYS"

    set badList = ""
    set ptr = 0
    while $listnext(pPropList,ptr,prop) {
        if '$$$comMemberDefined("Security.Applications",$$$cCLASSproperty,prop) {
            set badList = badList _ $listbuild(prop)
        }
    }
    return badList
}

}
