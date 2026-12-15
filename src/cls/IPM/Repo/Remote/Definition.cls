Class %IPM.Repo.Remote.Definition Extends %IPM.Repo.Http.Definition
{

Parameter DISPLAYNAME As STRING = "Remote Repository";

Parameter MONIKER As STRING = "registry";

Parameter MONIKERALIAS As STRING = "remote";

XData Commands [ XMLNamespace = "http://www.intersystems.com/PackageManager/CLI" ]
{
<commands>
<command name="repo">
<group name="Remote repository">

<modifier name="remote" aliases="r" description="Create/update a remote server repository" />
<modifier name="reset-defaults" value="false" description="Reset to default repository" />

<example description="Switch to test registery">
repo -r -n registry -url https://test.pm.community.intersystems.com/registry/ -user "test" -pass "test"
</example>

<example description="Reset to default registry (pm.community.intersystems.com) and it is equivalent to a command">
repo -r -n registry -reset-defaults
</example>
<example description=" ">
repo -r -n registry -url https://pm.community.intersystems.com/ -user "" -pass ""
</example>

</group>
</command>
</commands>
}

/// Returns a REST client to interact with this server.
Method GetPackageService() As %IPM.Repo.IPackageService
{
    set tClient = ##class(%IPM.Repo.Remote.PackageService).%New()
    set tClient.Location = ..URL
    set tClient.Username = ..Username
    set tClient.Password = ..Password
    set tClient.Token = ..Token
    set tClient.TokenAuthMethod = ..TokenAuthMethod
    quit tClient
}

/// Returns a REST client to publish modules/applications to this server.
Method GetPublishService() As %IPM.Repo.IPublishService
{
    set tClient = ##class(%IPM.Repo.Remote.PublishService).%New()
    set tClient.Location = ..URL
    set tClient.Username = ..Username
    set tClient.Password = ..Password
    set tClient.Token = ..Token
    set tClient.TokenAuthMethod = ..TokenAuthMethod
    quit tClient
}

/// Handles modifiers/data attributes provided from the package manager shell.
ClassMethod OnConfigure(
	pInstance As %IPM.Repo.Definition,
	pInteractive As %Boolean = 1,
	ByRef pModifiers,
	ByRef pData) As %Status
{
    set tSC = $$$OK
    try {
        set tUrl = $get(pModifiers("url"), pInstance.URL)
        if (pInteractive && (tUrl = "")) {
            set tPrompt = ..#URLPromptString
            set tResponse = ##class(%Library.Prompt).GetString(tPrompt, .tUrl)
            if (tResponse '= $$$SuccessResponse) {
                $$$ThrowStatus($$$ERROR($$$GeneralError, "Operation cancelled."))
            }
        }
        // A repo saved with a duplicate URL stays configurable, e.g. with -disable, until its URL changes
        if $data(pModifiers("url")) || (pInstance.%Id() = "") {
            do ..CheckRepoKeyUnique(pInstance, ..ComputeRepoKey(tUrl))
        }

        if ##class(%IPM.DataType.RepoLocation).Canonicalize(tUrl) '= ##class(%IPM.DataType.RepoLocation).Canonicalize(pInstance.URL) {
            // when repo URL changing - clear all existing credentials
            set pInstance.Username = ""
            set pInstance.Password = ""
            set pInstance.Token = ""
        }

        if $data(pModifiers("username"), tUsername) {
            set pInstance.Username = tUsername
        }
        if $data(pModifiers("password"), tPassword) {
            set pInstance.Password = tPassword
        }
        if $data(pModifiers("token"), tToken) {
            set pInstance.Token = tToken
        }

        if $data(pModifiers("publish"), tPublish) {
            set pInstance.DeploymentEnabled = tPublish
        }
        if tUrl'="" {
            set pInstance.URL = tUrl
        }
        if (pInstance.DeploymentEnabled = 1) {
            set tServer = ##class(%IPM.Repo.Remote.Definition).DeploymentServerOpen(1)
            if $isobject(tServer),tServer.%Id()'=pInstance.%Id() {
                set tServer.DeploymentEnabled = 0
                $$$ThrowOnError(tServer.%Save())
            }
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

Query PublishingServer() As %SQLQuery
{
    SELECT
        CASE
            WHEN DeploymentEnabled = 1 THEN 1
            WHEN Token IS NOT NULL THEN 2
            WHEN Username IS NOT NULL AND Password IS NOT NULL THEN 3
            ELSE 999
        END PublishOrder,
        ID, Name, URL
    FROM %IPM_Repo_Remote.Definition
    WHERE Enabled = 1
}

Method GetPublishingManager(ByRef status)
{
    return ##class(%IPM.Repo.Remote.PublishManager).%Get(.status)
}

ClassMethod LockFileValuesToModifiers(
	lockFileValues As %DynamicObject,
	Output modifiers)
{
    set modifiers("remote") = ""
    set modifiers("name") = lockFileValues.%Get("name")
    set modifiers("url") = lockFileValues.%Get("url")
    set modifiers("read-only") = lockFileValues.%Get("readOnly")

    // The following variables are set as system level variables for us to get
    // Naming convention for those follow the name of the repository, first converting any '-' to '_',
    // then removing everything except for alphabetic characters, numbers, and '_' to use as variable prefix
    // lastly, adds a suffix based on the modifier
    // Examples: <repo name>        - <prefix>
    //           "registry"         - "registry"
    //           "ORAS!Repo(5)?"    - "ORASRepo5"
    //           "My-Repository-2"  - "My_Repository_2"
    set prefix = $zstrip($replace(modifiers("name"), "-", "_"), "*E'N'A")
    set modifiers("username") = $system.Util.GetEnviron(prefix_"_username")
    set modifiers("password") = $system.Util.GetEnviron(prefix_"_password")
    set modifiers("token") = $system.Util.GetEnviron(prefix_"_token")
}

Method LockFileTypeGet()
{
    return ..#MONIKERALIAS
}

XData LockFileMapping
{
<Mapping xmlns="http://www.intersystems.com/jsonmapping">
  <Property Name="LockFileType" FieldName="type" />
  <Property Name="ReadOnly" FieldName="readOnly" />
  <Property Name="URL" FieldName="url" />
</Mapping>
}

Storage Default
{
<Data name="RemoteRepoDefinitionDefaultData">
<Subscript>"RemoteRepoDefinition"</Subscript>
<Value name="2">
<Value>Username</Value>
</Value>
<Value name="3">
<Value>Password</Value>
</Value>
<Value name="4">
<Value>URL</Value>
</Value>
<Value name="5">
<Value>Token</Value>
</Value>
<Value name="6">
<Value>DeploymentEnabled</Value>
</Value>
</Data>
<DefaultData>RemoteRepoDefinitionDefaultData</DefaultData>
<Type>%Storage.Persistent</Type>
}

}
