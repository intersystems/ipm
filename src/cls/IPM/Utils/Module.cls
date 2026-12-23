Include (%occInclude, %occErrors, %syConfig, %syPrompt, %IPM.Common, %IPM.Formatting)

Class %IPM.Utils.Module [ System = 3 ]
{

/// SSL/TLS config to use for HTTPS requests made by package manager code.
Parameter DefaultSSLConfigName As STRING [ Internal ] = "ZPMSSLConfig";

/// Returns the name of the default SSL config after creating if it it does not already exist.
ClassMethod CreateAndGetSSLConfig(ByRef pProperties) As %String
{
    set name = ..#DefaultSSLConfigName
    new $namespace
    set $namespace = "%SYS"
    if '##class(Security.SSLConfigs).Exists(name) {
        set pProperties("Description") = "Default SSL Config to be used by HealthShare Package Manager"
        set sc = ##class(Security.SSLConfigs).Create(name, .pProperties)
        $$$ThrowOnError(sc)
    }
    return name
}

ClassMethod LoadQualifiedReference(
	pReference As %IPM.Storage.QualifiedModuleInfo,
	ByRef pParams,
	ByRef pDependencyGraph,
	pLog As %IPM.General.AbstractHistory = "") As %Status
{
    set tSC = $$$OK
    try {
        #dim tReference As %IPM.Storage.QualifiedModuleInfo
        set tReference = pReference.%ConstructClone()
        set tSC = ..LoadModuleReference(tReference.ServerName, tReference.Name, tReference.VersionString, tReference.Deployed, tReference.PlatformVersion, .pParams, .pDependencyGraph, pLog)
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

ClassMethod LoadModuleReference(
	pServerName As %String,
	pModuleName As %String,
	pVersion As %String,
	pDeployed As %Boolean,
	pPlatformVersion As %String,
	ByRef pParams,
	ByRef pDependencyGraph,
	pLog As %IPM.General.AbstractHistory = "") As %Status
{
    // if install of module is already being logged, don't duplicate
    set prelogged = $case(pLog, "": 0, :1)

    // Keep a reference of the singleton in this process (which can be a new process!), so subsequent .%Get() calls return the same instance
    set configReference = ##class(%IPM.General.EnvironmentConfig).%Get()

    #dim tExpression As %IPM.General.SemanticVersionExpression
    set tSC = $$$OK
    try {
        // Backward-compatibility: if params isn't an array, use it as qstruct
        if $data(pParams) = 1 {
            set qstruct = pParams
        }
        if pLog = "" {
            if $get(pParams("cmd")) = "install" {
                set log = ##class(%IPM.General.HistoryTemp).InstallInit(pModuleName)
            } else {
                set log = ##class(%IPM.General.HistoryTemp).LoadInit(pModuleName)
            }
            $$$ThrowOnError(log.SetSource(pServerName))
            $$$ThrowOnError(log.SetVersion(pVersion))
        } else {
            set log = pLog
        }

        set tVerbose = $get(pParams("Verbose"))

        if '$data(pParams("qstruct")) {
            set qstruct = "ckd"
        } else {
            merge qstruct = pParams("qstruct")
        }

        #dim manager As %IPM.Repo.Manager
        set manager = ##class(%IPM.Repo.Manager).%Get(.tSC)
        $$$ThrowOnError(tSC)
        set tClient = manager.CheckServiceCache(pServerName,.tAvailable)
        if 'tAvailable {
            set tSC = $$$ERROR($$$GeneralError,$$$FormatText("Repository '%1' is unavailable.",pServerName))
            quit
        }
        set tModRef = ##class(%IPM.Storage.ModuleInfo).%New()
        // Pulled by the name the repository has it under, which can differ from a dependency's name
        set tModRef.Name = $listget($get(pDependencyGraph(pModuleName)), 8, pModuleName)
        set tModRef.VersionString = pVersion
        set tModRef.Deployed = pDeployed
        set tModRef.PlatformVersion = pPlatformVersion
        if pDeployed {
            $$$ThrowOnError(tModRef.PlatformVersions.Insert(pPlatformVersion))
        }

        // Make sure we're not downgrading.
        if '$get(pParams("PermitDowngrade")) {
            if ##class(%IPM.Storage.Module).NameExists(pModuleName) {
                set tInstModule = ##class(%IPM.Storage.Module).NameOpen(pModuleName,,.tSC)
                if $$$ISERR(tSC) {
                    quit
                }
                if $get(pParams("Install")),pModuleName'=$$$IPMModuleName,tInstModule.DeveloperMode,'$get(pParams("DeveloperMode"),0) {
                    set tSC = $$$ERROR($$$GeneralError, $$$FormatText("Cannot install '%1' over previously installed in developer mode", tInstModule.Name))
                    quit
                }
            }
        }

        // Ensure requested versions match those required by other modules in the namespace, excluding versions currently being installed
        // (the requirements of such modules are already known to be satisfied)
        set tSC = ..GetRequiredVersionExpression(pModuleName,,.pDependencyGraph,.tExpression,.tSourceList)
        if $$$ISERR(tSC) {
            quit
        }
        if 'tExpression.IsSatisfiedBy(tModRef.Version) {
            set tSourceString = $listtostring(tSourceList,"; ")
            set tSC = $$$ERROR($$$GeneralError,$$$FormatText("Requested version (%1 %2) does not satisfy the requirements of other modules installed in the current namespace (%3).",tModRef.Name,pVersion,tSourceString))
            quit
        }

        if tClient.Supports("GetModuleDirectory") {
            set tDirectory = tClient.GetModuleDirectory(tModRef)
            set tDeveloperMode = 0
            if (tModRef.Version.IsSnapshot() && $get(pParams("DeveloperMode"),0)) {
                // If we are loading a module in developer mode, and are loading a snapshot version of a dependency from disk,
                // also load the snapshot version of that dependency in developer mode.
                // This doesn't make sense if we're loading the dependency from a remote server.
                set tDeveloperMode = 1
            }
            set dotModules = ##class(%File).NormalizeDirectory(".modules", tDirectory)
            set tmpRepoMgr = ##class(%IPM.General.TempLocalRepoManager).%New(dotModules, 0)
            set tSC = ..LoadModuleFromDirectory(tDirectory,.pParams,tDeveloperMode,pServerName,log)
            set tSC = $$$ADDSC(tSC, tmpRepoMgr.CleanUp())
        } else {
            set tAsArchive = -1
            set tPayload = tClient.GetModule(tModRef, .tAsArchive)
            set serverDef = ##class(%IPM.Repo.Definition).ServerDefinitionKeyOpen(pServerName)
            set line = "Module "_pModuleName_" was downloaded from " _ pServerName
            if $isobject(serverDef) {
                set line = line_" ("_serverDef.Details_")"
            }
            $$$LogLine(line)
            set tFileName = ""
            if ($isobject(tPayload)) && (tPayload.%IsA("%Stream.FileBinary") ) {
                set tFileName = tPayload.Filename
            }

            if (tAsArchive<0) {
                // Read the file header
                set tHeader = tPayload.Read(2,.tSC)
                if (tHeader = $char(31, 139)) {
                    // This is a .tgz file
                    set tAsArchive = 1
                }
            }
            if (tFileName="") {
                set tFileName = "module." _ $select(tAsArchive: "tgz", 1: "xml")
            }
            do tPayload.Rewind()
            set tTmpStream = ##class(%Stream.FileBinary).%New()
            set tTmpStream.Filename = tFileName
            do tTmpStream.CopyFromAndSave(tPayload)

            if (tAsArchive) {
                set tSC = ..LoadModuleFromArchive(tModRef.Name,tModRef.VersionString,tTmpStream,.pParams, pServerName,log)
            } else {
                // Old format (TODO: officially deprecate): try loading a .xml file

                // Load without compiling -> Update legacy superclasses -> Compile
                if $data(qstruct) \ 2 = 1 {
                    set qstruct = $translate(qstruct,"c","")
                } elseif $data(qstruct("/compile")) {
                    kill qstruct("/compile")
                }
                $$$RedirectOutputToLog(tVerbose,set tSC = $system.OBJ.Load(tTmpStream.Filename,.qstruct, , .tLoaded))
                set tSC = $$$ADDSC(tSC, ##class(%IPM.Utils.LegacyCompat).UpdateSuperclassAndCompile(.tLoaded, .qstruct, tVerbose))
            }
            set errorMsg = "", success = 0
            if $$$ISOK(tSC) {
                set success = 1
            } else {
                set success = 0
                set errorMsg = $system.Status.GetErrorText(tSC)
            }
            if ($system.CLS.IsMthd(tClient, "CollectAnalytics")) {
                do tClient.CollectAnalytics("install", pModuleName, pVersion,success,errorMsg)
            }
        }
        if $$$ISERR(tSC) {
            quit
        }
    } catch e {
        if (e.Name["ZSOAP") {
            set tSC = $get(%objlasterror,e.AsStatus())
        } else {
            set tSC = e.AsStatus()
        }
    }
    if $isobject($get(log)) && (prelogged=0) {
		set tSC = $$$ADDSC(tSC, log.Finalize(tSC))
	}
    quit tSC
}

ClassMethod LoadModuleFromArchive(
	pModuleName As %String,
	pModuleVersion As %String,
	pArchiveStream As %Stream.Object,
	ByRef pParams,
	pRepository As %String = "",
	pLog As %IPM.General.AbstractHistory = "") As %Status
{
    set tSC = $$$OK
    try {
        set moduleRoot = ##class(%IPM.Repo.UniversalSettings).GetModuleRoot()
        // Custom roots are always pre-created by EnsureWritableDirectory at config time, so the fallback
        // only triggers for the default ipm/ path before first use — one level up reaches DataDirectory(), which always exists.
        set writeCheckDir = $select(##class(%File).DirectoryExists(moduleRoot): moduleRoot, 1: ##class(%File).GetDirectory(##class(%File).NormalizeFilename(moduleRoot)))
        if '##class(%Library.File).Writeable(writeCheckDir) {
            set msg = $$$FormatText("Insufficient file system permissions to write to '%1'. Cannot install module '%2'.", writeCheckDir, pModuleName)
            set tSC = $$$ERROR($$$GeneralError, msg)
            quit
        }

        set tTargetDirectory = ##class(%Library.File).NormalizeDirectory(moduleRoot _ pModuleName _ "/" _ pModuleVersion)
        if ##class(%File).DirectoryExists(tTargetDirectory) {
            // Delete it.
            set tSC = ##class(%IPM.Utils.File).RemoveDirectoryTree(tTargetDirectory)
            if $$$ISERR(tSC) {
                quit
            }
        }
        set tSC = ##class(%IPM.Utils.File).CreateDirectoryChain(tTargetDirectory)
        if $$$ISERR(tSC) {
            quit
        }
        set tTargetDirectory = ##class(%File).NormalizeFilenameWithSpaces(tTargetDirectory)
        set tSC = ##class(%IPM.General.Archive).Extract(pArchiveStream.Filename,tTargetDirectory,.tOutput)
        if $$$ISERR(tSC) {
            quit
        }
        for i=1:1:$get(tOutput) {
            $$$LogLine(tOutput(i))
        }

        set dotModules = ##class(%File).NormalizeDirectory(".modules", tTargetDirectory)
        set tmpRepoMgr = ##class(%IPM.General.TempLocalRepoManager).%New(dotModules, 0)
        set tSC = ..LoadModuleFromDirectory(tTargetDirectory, .pParams, , pRepository, pLog)
        set tSC = $$$ADDSC(tSC, tmpRepoMgr.CleanUp())
        if $$$ISERR(tSC) {
            quit
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

/// Returns the status of a <code>$system.OBJ.ImportDir</code> call without errors for files IRIS
/// cannot import (such as .DS_Store), so they do not fail the load. ImportDir still loads every other
/// file, but its returned status holds only the first error, so a real error is rebuilt from the log.
ClassMethod RemoveUnsupportedFileErrors(
	importSC As %Status,
	ByRef errorLog) As %Status
{
    if $$$ISOK(importSC) || '$get(errorLog) {
        return importSC
    }
    set sc = $$$OK
    for i=1:1:errorLog {
        if errorLog(i, "code") = $$$ImportUnknownType {
            continue
        }
        set entrySC = $system.Status.Error(errorLog(i, "code"), $get(errorLog(i, "param", 1)), $get(errorLog(i, "param", 2)), $get(errorLog(i, "param", 3)))
        if $data(errorLog(i, "embeddedstatus"), embeddedSC) {
            set entrySC = $$$EMBEDSC(entrySC, embeddedSC)
        }
        set sc = $$$ADDSC(sc, entrySC)
    }
    return sc
}

ClassMethod LoadModuleFromDirectory(
	pDirectory As %String,
	ByRef pParams,
	pOverrideDeveloperMode As %Boolean = 0,
	pRepository As %String = "",
	pLog As %IPM.General.AbstractHistory = "") As %Status
{
    set tSC = $$$OK
    try {
        set tVerbose = $get(pParams("Verbose"))
        // LoadNewModule goes all the way through Reload->Validate->Compile->Activate, also compiling the new module.
        set line = "Loading from "_pDirectory
        $$$LogLine(line)

        // Propagate all params to dependencies except those that should only apply to the top level module
        // pParams("Install") indicates this is a top-level module
        merge tParams = pParams
        if '$get(pParams("Install")) {
            set tParams("DeveloperMode") = pOverrideDeveloperMode
            // Do not pass these down so BuildDependencyGraph() does not get called more than necessary
            kill tParams("UpdateSnapshots")
            kill tParams("IgnoreInstalled")
        }

        if $get(pParams("Update")) {
            set tParams("cmd") = "update"
        } elseif $get(pParams("Install")) {
            zkill tParams("Install")
        }

        set tSC = ..LoadNewModule(pDirectory,.tParams,pRepository,pLog)
        if $$$ISERR(tSC) {
            quit
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

/// Given a path to a module.xml file (directory), tries to correlate it to an instance of <class>%IPM.Storage.Module</class>.
/// Throws errors.
ClassMethod GetModuleObjectFromPath(
	pPath As %String,
	Output pFound As %Boolean) As %IPM.Storage.Module
{
    set pFound = 0
    set pPath = ##class(%Library.File).NormalizeDirectory(pPath)
    set modulePath = pPath_"module.xml"
    if '##class(%Library.File).Exists(modulePath) {
        $$$ThrowStatus($$$ERROR($$$GeneralError,"File not found to obtain module object: "_modulePath))
    }
    // Binary so the XML parser decodes per the encoding declaration, not the process's default file translation table
    set stream = ##class(%Stream.FileBinary).%New()
    $$$ThrowOnError(stream.LinkToFile(modulePath))
    return ..GetModuleObjectFromStream(stream,.pFound)
}

/// Given a stream, tries to correlate it to an instance of <class>%IPM.Storage.Module</class>.
/// Throws errors.
ClassMethod GetModuleObjectFromStream(
	pStream As %Stream.Object,
	Output pFound As %Boolean) As %IPM.Storage.Module
{
    set pFound = 0
    set reader = ##class(%XML.Reader).%New()
    set sc = reader.OpenStream(pStream)
    $$$ThrowOnError(sc)
    do reader.Correlate("Module","%IPM.Storage.Module")
    set pFound = (reader.Next(.moduleObj, .sc) > 0)
    $$$ThrowOnError(sc)
    return $get(moduleObj)
}

/// Given a string, tries to correlate it to an instance of <class>%IPM.Storage.Module</class>.
/// Throws errors.
ClassMethod GetModuleObjectFromString(
	moduleXML As %String,
	Output found As %Boolean) As %IPM.Storage.Module
{
    // Create stream from XML text
    set stream = ##class(%Stream.GlobalCharacter).%New()
    do stream.Write(moduleXML)

    return ..GetModuleObjectFromStream(stream, .found)
}

/// Returns a semantic version expression capturing all version requirements for a given module name in the current namespace.
/// A list of modules to exclude may be provided (for example, if these modules would be updated at the same time).
///
/// If provided a dependency graph, will use versions defined there instead of what the SQL call returns.
/// This is especially important for the update command, where we want to check requirements with post-update versions as opposed to what's currently installed.
ClassMethod GetRequiredVersionExpression(
	moduleName As %String,
	excludeModules As %List = "",
	ByRef dependencyGraph,
	Output expression As %IPM.General.SemanticVersionExpression,
	Output sourceList As %List) As %Status
{
    set sc = $$$OK
    try {
        // Add modules from the dependency graph to the excludeModules list
        if ($data(dependencyGraph)) {
            do ..ConstructInvertedDependencyGraph(.dependencyGraph, .invertedDependencyGraph)
            set flatDepList = ..GetFlatDependencyListFromInvertedDependencyGraph(.invertedDependencyGraph)
            for i = 1:1:flatDepList.Count() {
                set excludeModules = excludeModules _ $listbuild(flatDepList.GetAt(i).Name)
            }
        }

        set expression = ##class(%IPM.General.SemanticVersionExpression).%New()
        set sourceList = ""

        set result = ##class(%IPM.Storage.Module).VersionRequirementsFunc(moduleName,excludeModules)
        if (result.%SQLCODE < 0) {
            $$$ThrowStatus($$$ERROR($$$SQLCode,result.%SQLCODE,result.%Message))
        }

        while result.%Next(.sc) {
            $$$ThrowOnError(sc)
            set version = result.%Get("Version")
            $$$ThrowOnError(##class(%IPM.General.SemanticVersionExpression).FromString(version,.versionExpr))
            set sourceList = sourceList_$listbuild($listtostring(result.%Get("ModuleNames"),", ")_": "_version)
            set expression = expression.And(versionExpr, moduleName, sourceList)
        }
        $$$ThrowOnError(sc)

        // Add modules from the dependency graph to the expression and sourceList objects
        if ($data(dependencyGraph)) {
            set key = ""
            for {
                set key = $order(dependencyGraph(moduleName, key))
                if (key = "") {
                    quit
                }
                // Name of module which requires this one + the version expression string it requires
                set requiringModuleName = $piece(key, " ")
                set version = dependencyGraph(moduleName, key)

                // Iterate over sourceList; if the required version expression is equivalent to this one, add this module name to that version
                set newVersion = 1
                for i=1:1:$listlength(sourceList) {
                    if $find($listget(sourceList, i), version) {
                        set $list(sourceList, i) = requiringModuleName _ ", " _ $list(sourceList, i)
                        set newVersion = 0
                        quit
                    }
                }
                // If this is a new required version expression, add a new item to the list
                if (newVersion) {
                    $$$ThrowOnError(##class(%IPM.General.SemanticVersionExpression).FromString(version, .versionExpr))
                    set sourceList = sourceList _ $listbuild(requiringModuleName _ ": " _ version)
                    set expression = expression.And(versionExpr, moduleName, sourceList)
                }
            }
        }
    } catch e {
        set expression = $$$NULLOREF
        set sourceList = ""
        set sc = e.AsStatus()
    }
    quit sc
}

/// Returns a flat list of dependents for a given module name (and optional version) <br />
/// <var>pRepoNames</var> is a $ListBuild list of repositories in which to search for dependents; if blank, only currently-installed modules (and any missing dependencies) are considered. <br />
/// @API.Method
/// @Modifier Availability InterSystems
ClassMethod GetDependentsList(
	Output pList As %Library.ListOfObjects(ELEMENTTYPE="%IPM.Storage.QualifiedModuleInfo"),
	Output pErrorList,
	pModuleName As %String,
	pModuleVersion As %String = "",
	pRepoNames As %List = "") As %Status
{
    set tSC = $$$OK
    kill pErrorList
    set pList = ##class(%Library.ListOfObjects).%New()
    if $get(pModuleName)="" {
        quit $$$OK
    }
    try {
        set tSC = ..BuildAllDependencyGraphs(pRepoNames,.tGraphs,.pErrorList)
        if $$$ISERR(tSC) {
            quit
        }

        // Find subscripts containing the requested module name (and possibly version) as a dependency
        set tDepList = ""
        for i=1:1:$get(tGraphs) {
            if $data(tGraphs(i,pModuleName),tInfo) {
                // Check for version match, if a version was specified.
                if (pModuleVersion '= "") && (pModuleVersion '= $listget(tInfo,3)) {
                    continue
                }

                set tQualRef = ##class(%IPM.Storage.QualifiedModuleInfo).%New()
                set tQualRef.ServerName = $listget(tGraphs(i),1)
                set tQualRef.Name = $listget(tGraphs(i),2)
                set tQualRef.VersionString = $listget(tGraphs(i),3)
                do pList.Insert(tQualRef)
            }
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

/// Returns a tree of dependents, with dependent modules at the root, for a given module name (and optional version) <br />
/// <var>pRepoNames</var> is a $ListBuild list of repositories in which to search for dependents; if blank, only currently-installed modules (and any missing dependencies) are considered. <br />
/// Tree subscripts are $lb(Name,VersionString,ServerName). <br />
/// @API.Method
/// @Modifier Availability InterSystems
ClassMethod GetDependentsAsTree(
	Output pTree,
	Output pErrorList,
	pModuleName As %String,
	pModuleVersion As %String = "",
	pRepoNames As %List = "") As %Status
{
    new %DepTree
    if $get(pModuleName)="" {
        quit $$$OK
    }
    set tSC = $$$OK
    kill pErrorList
    kill pTree
    try {
        set tSC = ..BuildAllDependencyGraphs(pRepoNames,.tGraphs,.pErrorList)
        if $$$ISERR(tSC) {
            quit
        }

        // Find subscripts containing the requested module name (and possibly version) as a dependency
        set tDepList = ""
        for i=1:1:$get(tGraphs) {
            if $data(tGraphs(i,pModuleName),tInfo) {
                // Check for version match, if a version was specified.
                if (pModuleVersion '= "") && (pModuleVersion '= $listget(tInfo,3)) {
                    continue
                }

                set tDepList = tDepList_$listbuild(i)
            }
        }

        // TODO: Handle cyclic dependencies?
        set tPointer = 0
        while $listnext(tDepList,tPointer,tDepIndex) {
            kill tInfo merge tInfo = tGraphs(tDepIndex)
            do ..InvertDependencies(pModuleName,.tInfo,.tTree)
            merge %DepTree = tTree
        }

        // Trim extra nodes from tree (i.e., those also dependend on by another module)
        set tRef = "%DepTree"
        for {
            set tRef = $query(@tRef)
            quit:tRef=""

            if $data(@tRef) > 10 {
                zkill @tRef
            }
        }

        merge pTree = %DepTree
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

ClassMethod InvertDependencies(
	pNodeName As %String,
	ByRef pGraph,
	Output pTree) [ Private ]
{
    set pTree=""
    set tSource = ""
    if ($listget(pGraph,2) = pNodeName) {
        set tKey = $listbuild(pNodeName,$listget(pGraph,3),$listget(pGraph,1))
        set pTree(tKey) = ""
    } else {
        set tKey = $listbuild(pNodeName,$listget(pGraph(pNodeName),3),$listget(pGraph(pNodeName),2))
        for {
            set tSource = $order(pGraph(pNodeName,tSource))
            set pTree(tKey) = ""
            quit:(tSource="")

            do ..InvertDependencies($piece(tSource," "),.pGraph,.tTree)
            merge pTree(tKey) = tTree
        }
    }
}

ClassMethod BuildAllDependencyGraphs(
	pRepoNames As %List = "",
	Output pGraphs,
	Output pErrorList) As %Status [ Internal ]
{
    #dim tModule As %IPM.Storage.Module
    set tSC = $$$OK
    kill pGraphs
    kill pErrorList
    try {
        if '$listlength(pRepoNames) {
            set tRes = ##class(%SQL.Statement).%ExecDirect(,"select Name from %IPM_Storage.ModuleItem")
            if (tRes.%SQLCODE < 0) {
                throw ##class(%Exception.SQL).CreateFromSQLCODE(tRes.%SQLCODE,tRes.%Message)
            }
            while tRes.%Next(.tSC) {
                if $$$ISERR(tSC) {
                    quit
                }

                set tModule = ##class(%IPM.Storage.Module).NameOpen(tRes.%Get("Name"),,.tSC)
                if $$$ISERR(tSC) {
                    quit
                }

                // Build dependency graph. Unlike case below, do not force "reload"
                kill tDependencyGraph,tSubModules
                set tGraphSC = tModule.BuildDependencyGraph(.tDependencyGraph,,,,,.tSubModules)

                // If there's an error, note it and just move on.
                if $$$ISERR(tGraphSC) {
                    // Non-fatal error
                    set pErrorList($increment(pErrorList)) = $listbuild("",tModule.Name,tModule.VersionString,tGraphSC)
                    continue
                }

                // Add dependency graph to pGraphs, subscripted by qualified module reference.
                set pGraphs($increment(pGraphs)) = $listbuild("",tModule.Name,tModule.VersionString)
                merge pGraphs(pGraphs) = tDependencyGraph
            }
            if $$$ISERR(tSC) {
                quit
            }
        } else {
            set tPointer = 0
            while $listnext(pRepoNames,tPointer,tRepoName) {
                set tRepo = ##class(%IPM.Repo.Definition).ServerDefinitionKeyOpen(tRepoName,,.tSC)
                if $$$ISERR(tSC) {
                    // Fatal error: repository name invalid
                    quit
                }

                if 'tRepo.Enabled {
                    continue
                }

                #dim tPackageService As %IPM.Repo.IPackageService
                set tPackageService = tRepo.GetPackageService()
                set tSearchCriteria = ##class(%IPM.Repo.SearchCriteria).%New()
                set tSearchCriteria.IncludePrerelease = tRepo.Prereleases
                set tSearchCriteria.IncludeSnapshots = tRepo.Snapshots
                set tList = tPackageService.ListModules(tSearchCriteria)
                for i=1:1:tList.Count() {
                    #dim tModRef As %IPM.Storage.ModuleInfo
                    set tModRef = tList.GetAt(i)

                    // Retrieve module manifest. A missing or unreadable manifest for one module must
                    // not abort discovery across every repository, so record it and move on.
                    try {
                        set tManifest = tPackageService.GetModuleManifest(tModRef)
                    } catch manifestEx {
                        set pErrorList($increment(pErrorList)) = $listbuild(tRepoName,tModRef.Name,tModRef.VersionString,manifestEx.AsStatus())
                        continue
                    }

                    set tReader = ##class(%XML.Reader).%New()
                    set tSC = tReader.OpenStream(tManifest)
                    if $$$ISERR(tSC) {
                        set pErrorList($increment(pErrorList)) = $listbuild(tRepoName,tModRef.Name,tModRef.VersionString,tSC)
                        continue
                    }
                    do tReader.Correlate("Module","%IPM.Storage.Module")
                    do tReader.Next(.tModule,.tCorrSC)
                    if $$$ISERR(tCorrSC) {
                        // Non-fatal error
                        set pErrorList($increment(pErrorList)) = $listbuild(tRepoName,tModRef.Name,tModRef.VersionString,tCorrSC)
                        continue
                    }

                    // Build dependency graph, ignoring currently-installed modules (the last argument)
                    kill tDependencyGraph,tSubModules
                    set tGraphSC = tModule.BuildDependencyGraph(.tDependencyGraph,,,,,.tSubModules,,,1)

                    // If there's an error, note it and just move on.
                    if $$$ISERR(tGraphSC) {
                        // Non-fatal error
                        set pErrorList($increment(pErrorList)) = $listbuild(tRepoName,tModRef.Name,tModRef.VersionString,tGraphSC)
                        continue
                    }

                    if '$data(tDependencyGraph) {
                        // No dependencies, don't bother recording anything.
                        continue
                    }

                    // Add dependency graph to pGraphs, subscripted by qualified module reference.
                    set pGraphs($increment(pGraphs)) = $listbuild(tRepoName,tModRef.Name,tModRef.VersionString)
                    merge pGraphs(pGraphs) = tDependencyGraph
                }
                if $$$ISERR(tSC) {
                    quit
                }
            }
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

/// Uninstalls all modules from the current namespace
ClassMethod UninstallAll(
	pForce As %Boolean,
	ByRef pParams) As %Status
{
    set tSC = $$$OK
    try {
        // Build simple dependency graph for all installed modules based on
        //  1) the list of all installed modules
        //  2) dependencies as listed in %IPM.Storage.Module.Dependencies
        // tModuleNames(moduleName) = "" for all modules
        // tModuleNames(dependency,moduleName) = "" if moduleName depends on dependency
        // tDependsOn(moduleName,dependency) = "" if moduleName depends on dependency
        // this is not recursive, so if A depends on B and B depends on C, neither tModulesNames(C,A) nor tDependsOn(A,C) are set

        set depRes = ##class(%SQL.Statement).%ExecDirect(,
            "select ModuleItem->Name ModName,Dependencies_Name DepName "_
            "from %IPM_Storage.ModuleItem_Dependencies")
        $$$ThrowSQLIfError(depRes.%SQLCODE, depRes.%Message)
        while depRes.%Next(.sc) {
            $$$ThrowOnError(sc)
            set modName = depRes.%Get("ModName")
            set depName = depRes.%Get("DepName")
            set tModuleNames(depName, modName) = ""
            set tDependsOn(modName, depName) = ""
        }
        $$$ThrowOnError(sc)

        // Get list of all installed modules
        do ##class(%IPM.Main).GetListModules(,,.modList)
        for i = 1:1:modList {
            set name = $listget(modList(i),1)
            set simpleModList(name) = ""
            // list of modules must be from here because modules without dependencies won't appear in %IPM_Storage.ModuleItem_Dependencies
            set tModuleNames(name) = ""
        }

        // Iterate through list of modules to uninstall, removing any that are missing
        set module = ""
        for {
            set module = $order(tModuleNames(module))
            if (module = "") {
                quit
            }
            if '$data(simpleModList(module)) {
                $$$LogLine("Module "_module_" is missing, skipping uninstall", $$$Warning)
                kill tModuleNames(module)
            }
        }

        set tProgressMade = 1
        for {
            if '$data(tModuleNames) {
                quit
            }
            if 'tProgressMade {
                set tFirstSC = $$$ERROR($$$GeneralError,"Unable to uninstall all modules.")
                set tSC = $system.Status.AppendStatus(tFirstSC,tSC) // Append any previous errors (which may be causes or unrelated)
                $$$ThrowStatus(tSC)
            }
            set tProgressMade = 0

            // Loop over "dependents" array to delete each module that has nothing left that depends on it.
            // If a module fails to uninstall, modules that it depends on will not be uninstalled, unless
            // pForce is true.
            set tModuleName = ""
            for {
                set tModuleName = $order(tModuleNames(tModuleName))
                if (tModuleName = "") {
                    quit
                }

                if tModuleName = $$$IPMModuleName {
                    // don't uninstall IPM itself
                    kill tModuleNames(tModuleName)
                    continue
                }

                if ($data(tModuleNames(tModuleName)) > 1) {
                    // If there are dependencies left that have not been uninstalled yet, skip this module.
                    continue
                }

                if $data(tFailedModules(tModuleName)) {
                    // If we have already tried unsuccessfully to uninstall a given module, don't try again.
                    continue
                }

                kill tParams
                merge tParams = pParams
                $$$LogLine("Uninstalling "_tModuleName,,1)
                set tOneSC = ##class(%IPM.Storage.Module).Uninstall(tModuleName,pForce,,.tParams)
                if $$$ISOK(tOneSC) || pForce {
                    // If we are forcing uninstallation of everything that can be uninstalled,
                    // treat the module in question as uninstalled even if something went fatally wrong.
                    set tDependentModule = ""
                    for {
                        set tDependentModule = $order(tDependsOn(tModuleName,tDependentModule))
                        if (tDependentModule = "") {
                            quit
                        }
                        kill tModuleNames(tDependentModule,tModuleName)
                    }
                    kill tDependsOn(tModuleName)
                    kill tModuleNames(tModuleName)
                    set tProgressMade = 1
                }
                if $$$ISERR(tOneSC) {
                    $$$LogLine("Error uninstalling "_tModuleName_": "_$system.Status.GetErrorText(tOneSC), $$$Error, 1)
                    set tSC = $system.Status.AppendStatus(tSC,tOneSC)
                    set tFailedModules(tModuleName) = ""
                }
            }
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

/// If <var>pSnapshots</var> is empty, lists all modules.
/// If 1, only snapshots; if 0, only non-snapshots.
ClassMethod GetInstalledModuleListSQL(
	Output pSQL As %String,
	pSnapshots As %Boolean = "") As %Status
{
    set pSQL = "select Name from %IPM_Storage.ModuleItem"
    if (pSnapshots = 0) {
        set pSQL = pSQL_" where Version_Build <> 'snapshot'"
    } elseif (pSnapshots = 1) {
        set pSQL = pSQL_" where Version_Build = 'snapshot'"
    }
    set pSQL = pSQL_" order by Name"
    quit $$$OK
}

ClassMethod GetModuleListSQL(Output pSQL As %String) As %Status
{
    try {
        set tSC = $$$OK
        set pSQL = "select * from %IPM_Utils.Module_GetAvailableModuleNames()"
    } catch ex {
        set tSC = ex.AsStatus()
    }
    quit tSC
}

Query GetAvailableModuleNames() As %Query(ROWSPEC = "Name:%String") [ SqlProc ]
{
}

ClassMethod GetAvailableModuleNamesExecute(ByRef qHandle As %Binary) As %Status
{
    set tSC = $$$OK
    try {
        set tSearchCriteria = ##class(%IPM.Repo.SearchCriteria).%New()
        set tSC = ##class(%IPM.Repo.Utils).SearchRepositoriesForModule(tSearchCriteria,.tResults)
        if $$$ISERR(tSC) {
            quit
        }
        for i=1:1:tResults.Count() {
            #dim tRef As %IPM.Storage.QualifiedModuleInfo = tResults.GetAt(i)
            set qHandle(tRef.Name) = ""
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

ClassMethod GetAvailableModuleNamesFetch(
	ByRef qHandle As %Binary,
	ByRef Row As %List,
	ByRef AtEnd As %Integer = 0) As %Status [ PlaceAfter = GetAvailableModuleNamesExecute ]
{
    set qHandle = $order(qHandle($get(qHandle)))
    if (qHandle = "") {
        set AtEnd = 1
    } else {
        set Row = $listbuild(qHandle)
    }
    quit $$$OK
}

ClassMethod GetAvailableModuleNamesClose(ByRef qHandle As %Binary) As %Status [ PlaceAfter = GetAvailableModuleNamesExecute ]
{
    quit $$$OK
}

Query GetModuleList(
	pServer As %String,
	pShowAllVersions As %Boolean) As %Query(ROWSPEC = "Name:%String,Version:%String,Repository:%String,Description:%String,Origin:%String,AllVersions:%String,PlatformVersions:%String") [ SqlProc ]
{
}

ClassMethod GetModuleListExecute(
	ByRef qHandle As %Binary,
	pServer As %String,
	pShowAllVersions As %Boolean = 0) As %Status
{
    if (pServer = "") {
        set qHandle = ""
        quit $$$OK
    }
    set tSC = $$$OK
    try {
        set tServer = ##class(%IPM.Repo.Definition).ServerDefinitionKeyOpen(pServer,,.tSC)
        if $$$ISERR(tSC) {
            quit
        }

        set tClient = tServer.GetPackageService()
        set tList = ""
        try {
            if tClient.IsAvailable() {
                set tSearchCriteria = ##class(%IPM.Repo.SearchCriteria).%New()
                set tSearchCriteria.IncludePrerelease = tServer.Prereleases
                set tSearchCriteria.IncludeSnapshots = tServer.Snapshots
                set tSearchCriteria.AllVersions = pShowAllVersions
                set tList = tClient.ListModules(tSearchCriteria)
            }
        } catch e {
            write !, "Skipping repo '" _ pServer _ "': " _ $system.Status.GetErrorText(e.AsStatus())
        }
        if $isobject(tList) {
            set platformVersion = $$$CurrentPlatformVersion
            for i=1:1:tList.Count() {
                set tMod = tList.GetAt(i)
                if 'pShowAllVersions && 'tMod.IsCompatibleWithPlatform(platformVersion) {
                    continue
                }
                set qHandle($increment(qHandle)) = $listbuild(tMod.Name,tMod.Version.ToString(),tMod.Repository,tMod.Description, tMod.Origin, tMod.AllVersions, tMod.FormatPlatformVersions())
            }
        }

        set qHandle = ""
    } catch e {
        if (e.Name["ZSOAP") {
            set tSC = $get(%objlasterror,e.AsStatus())
        } else {
            set tSC = e.AsStatus()
        }
    }
    quit tSC
}

ClassMethod GetModuleListFetch(
	ByRef qHandle As %Binary,
	ByRef Row As %List,
	ByRef AtEnd As %Integer = 0) As %Status [ PlaceAfter = GetModuleListExecute ]
{
    set qHandle = $order(qHandle(qHandle),1,Row)
    set:qHandle="" AtEnd = 1
    quit $$$OK
}

ClassMethod GetModuleListClose(ByRef qHandle As %Binary) As %Status [ PlaceAfter = GetModuleListExecute ]
{
    quit $$$OK
}

Query ListProcessorAttributes(pProcessorClass As %String) As %Query(ROWSPEC = "Name:%String,Type:%String,Description:%String,Default:%String,Required:%Boolean,VALUELIST:%String,DISPLAYLIST:%String,MINLEN:%String,MAXLEN:%String,MINVAL:%Integer,MAXVAL:%Integer") [ SqlProc ]
{
}

ClassMethod ListProcessorAttributesExecute(
	ByRef qHandle As %Binary,
	pProcessorClass As %String = "") As %Status
{
    set tSC = $$$OK
    try {
        set qHandle("pointer") = ""
        set tSuper = "%IPM.ResourceProcessor.Abstract"
        if '$$$comClassDefined(pProcessorClass) && $$$comClassDefined($$$DefaultProcessorPackageDot_pProcessorClass) {
            set pProcessorClass = $$$DefaultProcessorPackageDot_pProcessorClass
        }
        if '$classmethod(pProcessorClass,"%Extends",tSuper) {
            set tSC = $$$ERROR($$$GeneralError,$$$FormatText("Class '%1' does not extend '%2'",pProcessorClass,tSuper))
            quit
        }
        set tSC = $classmethod(pProcessorClass,"GetAttributeMetadata",.tMetadata)
        if $$$ISERR(tSC) {
            quit
        }
        merge qHandle("data") = tMetadata
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

ClassMethod ListProcessorAttributesFetch(
	ByRef qHandle As %Binary,
	ByRef Row As %List,
	ByRef AtEnd As %Integer = 0) As %Status [ PlaceAfter = ListAttributesExecute ]
{
    set qHandle("pointer") = $order(qHandle("data",qHandle("pointer")),1,Row)
    if (qHandle("pointer") = "") {
        set AtEnd = 1
    }
    quit $$$OK
}

ClassMethod ListProcessorAttributesClose(ByRef qHandle As %Binary) As %Status [ PlaceAfter = ListAttributesExecute ]
{
    quit $$$OK
}

ClassMethod GetModuleNameFromXML(
	pDirectory As %String,
	Output name As %String) As %Status
{
    set stream=##class(%Stream.FileBinary).%New()
    set tSC = stream.LinkToFile(pDirectory_"module.xml")
    return:$$$ISERR(tSC) tSC
    set tSC = ##class(%XML.XPATH.Document).CreateFromStream(stream, .tDocument)
    return:$$$ISERR(tSC) tSC
    set tSC = tDocument.EvaluateExpression("/Export/Document/Module/Name", "text()", .tRes)
    if $$$ISERR(tSC) return tSC
    set name = $$$lcase(tRes.GetAt(1).Value)
    return $$$OK
}

/// Parses defaults defined in the module.xml that look like this:
/// ```
/// <Defaults>
///     <Parameter Name="ArbitraryDefault">1234</Parameter>
///     <Parameter Name="NoTransaction">1</Parameter>
///     <Parameter Name="NoLock">1</Parameter>
/// </Defaults>
/// ```
///
/// Returns results as multidimensional array
ClassMethod GetModuleDefaultsFromXML(
	pDirectory As %String,
	Output defaults)
{
  set module = ..GetModuleObjectFromPath(pDirectory, .found)
  if 'found {
    quit
  }

  do module.GetDefaultParameters(.defaults)
}

ClassMethod ExportDocumentForObject(
	pSourceModule As %IPM.Storage.Module,
	Output pSourceControlOutput) As %Status
{
    set tSC = $$$OK
    set tCookie = ""
    try {
        new %SourceControl

        do ##class(%IPM.Utils.Module).BeginCaptureOutput(.tCookie)

        do ##class(%Studio.SourceControl.Interface).SourceControlCreate()

        set tDocName = pSourceModule.Name_".ZPM"

        set tSC = ##class(%Studio.SourceControl.Interface).GetStatus(tDocName,.tIsInSourceControl,.tIsEditable)
        $$$ThrowOnError(tSC)

        if tIsInSourceControl && 'tIsEditable {
            // Try to make the document editable.
            set tSC = ##class(%IPM.ExtensionBase.SourceControl.Interface).%OnMakeModuleEditable(pSourceModule)
            $$$ThrowOnError(tSC)
        }

        // Did we actually make the document editable?
        set tSC = ##class(%Studio.SourceControl.Interface).GetStatus(tDocName,,.tIsEditable)
        $$$ThrowOnError(tSC)

        // If still not editable, error out.
        if 'tIsEditable {
            $$$ThrowStatus($$$ERROR($$$ItemNotCheckedOut,tDocName))
        }

        set tModuleStream = ##class(%IPM.StudioDocument.ModuleStream).NameOpen(pSourceModule.Name,,.tSC)
        if $listfind($listfromstring($system.Status.GetErrorCodes(tSC)),$$$KeyValueNotFoundOpen) {
            // It's possible that only the module exists - we'll skip the merge with the document's content if it does.
            set tSC = $$$OK
        }
        if $$$ISERR(tSC) {
            quit
        }

        if $isobject(tModuleStream) {
            // Extract comments from existing document stream
            set tHandler = ##class(%IPM.Utils.XMLCommentHandler).%New()
            set tReader = ##class(%XML.SAX.Parser).%New()
            set tSC = ##Class(%XML.SAX.Parser).ParseStream(tModuleStream.Contents,tHandler)
            $$$ThrowOnError(tSC)
        }

        // Use document API
        #dim tExportStream As %Stream.Object
        set tSC = pSourceModule.XMLExportToStream(.tExportStream,,"literal,indent")
        if $$$ISERR(tSC) {
            quit
        }

        if $isobject(tModuleStream) {
            // Reapply comments to exported XML stream
            set tSC = tHandler.Reapply(.tExportStream)
            $$$ThrowOnError(tSC)
        }

        // Save the document.
        set tRtn = ##class(%Library.RoutineMgr).%OpenId(tDocName)
        if (tRtn = $$$NULLOREF) {
            set tSC = $$$ERROR($$$GeneralError,$$$FormatText("Module %1 does not exist.",pModuleName))
            quit
        }

        // NOTE: tRtn.Code is a %IPM.StudioDocument.Module
        do tRtn.Code.Code.Clear()
        set tHeader = tExportStream.ReadLine()
        if ($extract(tHeader,1,2) '= "<?") {
            do tRtn.Code.Code.WriteLine("<?xml version=""1.0""?>")
        }
        do tExportStream.Rewind()
        set tSC = tRtn.Code.Code.CopyFrom(tExportStream)
        if $$$ISERR(tSC) {
            quit
        }

        set tSC = tRtn.%Save()
        if $$$ISERR(tSC) {
            quit
        }
    } catch e {
        set tSC = e.AsStatus()
    }

    // Ensure I/O redirection ends.
    do ##class(%IPM.Utils.Module).EndCaptureOutput(tCookie,.pSourceControlOutput)
    quit tSC
}

/// Loads the desired version of the module and invokes appropriate lifecycle phase.
/// May be called on an install or load or update.
ClassMethod LoadNewModule(
	pDirectory As %String,
	ByRef pParams,
	pRepository As %String = "",
	pLog As %IPM.General.AbstractHistory = "") As %Status
{
	if $data(pLog) # 2 = 0 {
		set pLog = ""
	}
    set tSC = $$$OK
    set tInitTLevel = $tlevel
    try {
        set newModuleObj = ..GetModuleObjectFromPath(pDirectory,.foundNewModuleObj)
        if foundNewModuleObj {
            do newModuleObj.GetDefaultParameters(.defaults)
        }
        merge params = defaults
        merge params = pParams

        set tVerbose = $get(params("Verbose"))
        set tUseTransactions = '($get(params("NoTransaction"),0) || $get(params("NoJournal"),0))
        set isUpdate = $get(params("Update"),0)
        if '$data(params("qstruct")) {
            set qstruct = "ck"_$select(tVerbose:"d",1:"-d")
        }
        set commandLineModuleName = $get(params("ModuleName"))

        set pDirectory = ##class(%File).NormalizeDirectory("",pDirectory)

        if ($get(params("NoJournal"),0) '= 0) {
            // Disable journalling with process-level switch.
            set tJournalMgr = ##class(%IPM.Utils.JournalManager).%New(0)
        } elseif tUseTransactions {
            tstart
        }

        set toVersion = ""
        set toVersionString = ""
        set fromVersion = ""
        set fromVersionString = ""
        set moduleCurrent = ""
        if foundNewModuleObj {
            set toVersion = newModuleObj.Version
            set toVersionString = newModuleObj.VersionString
            // Cannot simply get name from pParams because load command doesn't take in module name
            set moduleCurrent = ##class(%IPM.Storage.Module).NameOpen(newModuleObj.Name)
        }
        if moduleCurrent '= "" {
            set fromVersion = moduleCurrent.Version
            set fromVersionString = moduleCurrent.VersionString
            if foundNewModuleObj && (newModuleObj.Packaging = "database") {
                // Captured before the load below overwrites this module's manifest, so the database
                // install can tell a dependency this package dropped from a module the user installed.
                set params("PreviousDependencies") = moduleCurrent.GetDependencyNames()
            }
        }
        if (fromVersion '= "") && (toVersion '= "") {
            if fromVersion.Follows(toVersion) {
                set msg = $$$FormatText("Cannot downgrade %1 from version %2 to %3. To downgrade a module, you must first run the uninstall command. Then, run the install or load command with the desired module version.",newModuleObj.Name,fromVersionString,toVersionString)
                $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
            }
            set cmd = $get(params("cmd"))
            if ((cmd = "install") || (cmd = "load")) && '$get(params("Force"),0) && '$get(params("DeveloperMode"),0) && (toVersion.Follows(fromVersion)) && (newModuleObj.UpdatePackage '= "") {
                set msg = $$$FormatText("Cannot perform an update of %1 from version %2 to %3 using the 'install' or 'load' commands. Please use the 'update' command instead. If you are intentionally trying to bypass running update steps, please use the -force flag for 'install' or 'load'.", newModuleObj.Name, fromVersionString, toVersionString)
                $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
            }
        }

        // Without a transaction, everything written from here on is kept even if the load fails.
        if 'tUseTransactions && $isobject(pLog) {
            do pLog.SetCommitted()
        }

        // Mark relevant resources for update
        if (commandLineModuleName '= "") && ($get(params("cmd")) = "update") {
            set tSC = moduleCurrent.GetResolvedReferences(.resourceArray, 1)
            set moduleKey = ""
            for {
                set moduleKey = $order(resourceArray(moduleKey))
                if (moduleKey = "") {
                    quit
                }
                set resourceKey = ""
                for {
                    set resourceKey = $order(resourceArray(moduleKey, resourceKey))
                    if (resourceKey = "") {
                        quit
                    }
                    do ##class(%IPM.Storage.ResourceReference).MarkResourceForUpdate(resourceKey)
                }
            }
        }

        // This loads the new version of the module into storage. Overrides the module context of the currently installed module, if it exists.
        $$$RedirectOutputToLog(tVerbose,set tSC = $system.OBJ.Load(pDirectory_"module.xml","d",,.tLoadedList))
        $$$ThrowOnError(tSC)

        set tFirstLoaded = $order(tLoadedList(""))
        if (tFirstLoaded = "") {
            $$$ThrowStatus($$$ERROR($$$GeneralError,"No module definition found."))
        }
        if ($order(tLoadedList(tFirstLoaded)) '= "") {
            $$$ThrowStatus($$$ERROR($$$GeneralError,"module.xml contains multiple documents."))
        }
        set tFirstLoaded = $$$lcase(tFirstLoaded)
        if ($piece(tFirstLoaded,".",*) '= "zpm") {
            $$$ThrowStatus($$$ERROR($$$GeneralError,"No module definition found."))
        }

        set tDisplayName = $piece(tFirstLoaded, ".", 1, *-1)
        set tModuleName = $$$lcase(tDisplayName)

        if foundNewModuleObj {
            // Check that on an update command with -path flag, the module in the path matches the base module specified for update.
            if (commandLineModuleName '= "") && (newModuleObj.Name '= commandLineModuleName) && (newModuleObj.ExternalName '= commandLineModuleName){
              set msg = $$$FormatText("The specified path does not contain a module matching the specified module to update. Module in path = %1. Specified module = %2.",newModuleObj.Name,commandLineModuleName)
              $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
            }
        }

        if (pRepository '= "") {
            // Force developer mode to be 0 if repository is read only.
            if ##class(%IPM.Repo.Definition).ServerDefinitionKeyExists(pRepository, .tRepositoryId) {
                if +##class(%IPM.Repo.Definition).ReadOnlyGetStored(tRepositoryId) {
                    // Set in params directly so that this value gets transmitted downstream
                    set params("DeveloperMode") = 0
                    $$$LogLine("Repository "_pRepository_" is Read-Only so "_tDisplayName_" will be loaded in non-developer mode")
                }
            }
        }

        set tModule = ##class(%IPM.Storage.Module).NameOpen(tModuleName,,.tSC)
        $$$ThrowOnError(tSC)
		if $isobject(pLog) {
			$$$ThrowOnError(pLog.SetName(tModuleName))
			$$$ThrowOnError(pLog.SetVersion(tModule.VersionString))
		}
        set tModule.Repository = pRepository

        if $data(params("DeveloperMode"),tDeveloperMode) {
            // Mark module as not deployed if installing with dev mode
            set tModule.Deployed = 0
            set tModule.DeveloperMode = tDeveloperMode
            set tModule.Root = pDirectory
            set tSC = tModule.%Save()
            $$$ThrowOnError(tSC)
        } else {
            set tDeveloperMode = +tModule.DeveloperMode
        }

        if (tDeveloperMode && tUseTransactions) {
            // In developer mode, save the module manifest so we can fix it even if errors occur afterward.
            tcommit
            if $isobject(pLog) {
                do pLog.SetCommitted()
            }

            // Nested transactions in underlying calls to LoadNewModule during the dependency resolution process may be rolled back at the end of this method.
            // To debug a dependency, that module itself should be loaded in "developer mode"
            tstart
        }

        $$$ThrowOnError(##class(%IPM.Storage.Module).CheckSystemRequirements(tModuleName))

        kill params("ModuleName") // Ensure module name is not passed down to dependency loads
        // If lock file is to be created, add the module name to params so lock file is just created for base module and not any of the dependency modules loaded
        if $get(params("CreateLockFile"), 0) && '$data(params("LockFileModule")){
            set params("LockFileModule") = tModule.Name
        }
        // For database packages, all dependencies are compiled into IRIS.DAT — skip LoadDependencies.
        // Fetching deps from a registry would fail (code isn't installed yet before the DB swap).
        // %Reload registers their metadata from the deps/ directory once the swap completes.
        if tModule.Packaging '= "database" {
            do ..LoadDependencies(tModule,, .params)
        }

        $$$RedirectOutputToLog(tVerbose,set tSC = $system.OBJ.Load(pDirectory_"module.xml","d",,.tLoadedList))
        $$$ThrowOnError(tSC)
        set tSC = tModule.%Reload()
        $$$ThrowOnError(tSC)

        if (tDeveloperMode && tUseTransactions) {
            // In developer mode, commit load of dependencies (if all went well) and don't wrap reload/compile of this module's code
            // in a transaction; we want to be able to debug!
            tcommit
        }
        set params("RootDirectory") = pDirectory
        $$$LogLine("Loading "_tDisplayName_" in process "_$job)
        // We're running everything up through ApplyUpdateSteps (including Activate) so idempotent Invokes are still a good way to add new features with automation needed.
        set lifeCyclePhase = $select(isUpdate: "ApplyUpdateSteps", 1: "Activate")
        // A database install commits this transaction once its swap lands.
        set params("InstallTLevel") = tInitTLevel
        set tSC = ##class(%IPM.Storage.Module).ExecutePhases(tModuleName, $listbuild(lifeCyclePhase), 1, .params, pLog)
        if 'tDeveloperMode && tUseTransactions {
            if $$$ISOK(tSC) && ($tlevel > tInitTLevel) {
                tcommit
            }
            // Also true when a database install committed and then failed. Its changes are kept.
            if ($tlevel = tInitTLevel) && $isobject(pLog) {
                do pLog.SetCommitted()
            }
        }
        $$$ThrowOnError(tSC)
        do tModule.WriteAfterInstallMessage()
    } catch e {
        set tSC = e.AsStatus()
    }
    if $tlevel > tInitTLevel {
        while ($tlevel > tInitTLevel) {
            trollback 1
        }
    }
    quit tSC
}

/// Load dependencies of a module in a synchronous manner, one at a time, in the correct order.
/// This method builds a dependency graph (optionally with phases) and installs missing dependencies.
ClassMethod LoadDependencies(
	pModule As %IPM.Storage.Module,
	phaseList As %List = "",
	ByRef pParams)
{
    set isVerbose = $get(pParams("Verbose"),0)

    set reloadSnapshots = +$get(pParams("UpdateSnapshots"))
    set permitDowngrade = +$get(pParams("PermitDowngrade"))
    set ignoreInstalled = +$get(pParams("IgnoreInstalled"))
    set coUpdatingModules = $get(pParams("CoUpdatingModules"))
    $$$LogLine("Building dependency graph...",, 1)
    set sc = pModule.BuildDependencyGraph(.dependencyGraph,,reloadSnapshots,,phaseList,,,,ignoreInstalled,,permitDowngrade,,,,.coUpdatingModules)
    $$$ThrowOnError(sc)
    $$$LogLine("Done.",, 1)

    // Install dependencies from the graph
    do ..ConstructInvertedDependencyGraph(.dependencyGraph, .invertedDependencyGraph)
    $$$LogLine("Created inverted dependency graph from dependency graph")

    #dim flatDepList As %Library.ListOfObjects
    set flatDepList = ..GetFlatDependencyListFromInvertedDependencyGraph(.invertedDependencyGraph)
    $$$LogLine("Constructed flat dependency list from inverted dependency graph")
    $$$LogLine("Starting installation of dependencies...")
    $$$LogLine("")

    set coUpdatingModules = ""
    for i = 1:1:flatDepList.Count() {
        set coUpdatingModules = coUpdatingModules _ $listbuild(flatDepList.GetAt(i).Name)
    }
    set pParams("CoUpdatingModules") = coUpdatingModules

    for i = 1:1:flatDepList.Count() {
        #dim moduleReference As %IPM.Storage.QualifiedModuleInfo
        set moduleReference = flatDepList.GetAt(i)
        if (moduleReference.ServerName = "") {
            // Ignore modules already installed that do not need to be installed again
            continue
        }
        set sc = ..LoadModuleReference(moduleReference.ServerName, moduleReference.Name, moduleReference.VersionString, moduleReference.Deployed, moduleReference.PlatformVersion, .pParams, .dependencyGraph)
        $$$ThrowOnError(sc)
    }

    // Create lock file if specified for this module
    if $get(pParams("CreateLockFile"), 0) && (pModule.Name = $get(pParams("LockFileModule"))) {
        try {
            do ##class(%IPM.General.LockFile).CreateLockFileForModule(pModule, flatDepList, .pParams)
        } catch (ex) {
            set line = "Error creating lock file for " _ pModule.Name _ " - " _ ex.DisplayString()
            $$$LogLine(line, $$$Error)
        }
    }
}

/// Builds a dependency graph of module's installed transitive dependencies from local records only,
/// in the layout of <method>%IPM.Storage.Module.BuildDependencyGraph</method>. Every dependency is
/// included regardless of Scope. Declared dependencies with no installed record and module itself
/// are left out.
ClassMethod BuildInstalledDependencyGraph(
	module As %IPM.Storage.Module,
	Output dependencyGraph)
{
    kill dependencyGraph
    set modules(module.Name) = module
    // Walk from module's in-memory dependencies, which can differ from its stored record.
    for i = 1:1:module.Dependencies.Count() {
        set names = ##class(%IPM.Storage.Module).GetKnownDependencies(module.Dependencies.GetAt(i).Name)
        set ptr = 0
        while $listnext(names, ptr, name) {
            if $data(modules(name)) || '##class(%IPM.Storage.Module).NameExists(name) {
                continue
            }
            set depModule = ##class(%IPM.Storage.Module).NameOpen(name, , .sc)
            $$$ThrowOnError(sc)
            set modules(name) = depModule
            set dependencyGraph(name) = $listbuild(1, "", depModule.VersionString, depModule.DisplayName, "", depModule.Deployed, depModule.PlatformVersion)
        }
    }

    // Edges only between nodes: the sort never resolves an edge to a missing node.
    set parentName = ""
    for {
        set parentName = $order(modules(parentName), 1, parent)
        quit:parentName=""
        set parentInfo = parent.Name _ " " _ parent.VersionString
        for i = 1:1:parent.Dependencies.Count() {
            set dep = parent.Dependencies.GetAt(i)
            if $data(dependencyGraph(dep.Name)) {
                set dependencyGraph(dep.Name, parentInfo) = dep.VersionString
            }
        }
    }
}

/// Construct an inverted dependency graph from the dependency graph of a module. <br />
/// @Argument	pDependencyGraph			Dependency graph constructed. <br />
/// @Argument	pInvertedDependencyGraph	Inverted dependency graph constructed. <br />
ClassMethod ConstructInvertedDependencyGraph(
	ByRef pDependencyGraph,
	Output pInvertedDependencyGraph)
{
    set moduleName = ""
    while 1 {
        set moduleName = $order(pDependencyGraph(moduleName), 1, data)
        if (moduleName = "") {
            quit
        }
        // pInvertedDependencyGraph(<module>) holds repository, version, deployed flag and
        // platform version (see BuildDependencyGraph for the full node layout).
        // pInvertedDependencyGraph(<module>, <depends on>) = "" marks a remaining dependency edge.
        set pInvertedDependencyGraph(moduleName) = $list(data, 2, 3) _ $list(data, 6, 7)
        set dependentKey = ""
        for {
            set dependentKey = $order(pDependencyGraph(moduleName, dependentKey))
            if (dependentKey = "") {
                quit
            }
            set pInvertedDependencyGraph($piece(dependentKey, " "), moduleName) = ""
        }
    }
}

/// Given an inverted dependency graph, construct an ordered dependency list.
/// The ordering is from least dependent module to most dependent. It is essentially a
/// flattened dependency graph. <br />
/// @Argument	pInvertedDependencyGraph		Inverted dependency graph. <br />
ClassMethod GetFlatDependencyListFromInvertedDependencyGraph(ByRef pInvertedDependencyGraph) As %Library.ListOfObjects(ELEMENTTYPE="%IPM.Storage.QualifiedModuleInfo")
{
    #dim moduleReference As %IPM.Storage.QualifiedModuleInfo
    set orderedDependencyList = ##class(%Library.ListOfObjects).%New()
    set moduleName = ""
    set removedThisPass = 0
    while 1 {
        if '$data(pInvertedDependencyGraph) {
            quit
        }
        set moduleName = $order(pInvertedDependencyGraph(moduleName))
        if (moduleName = "") {
            // A pass that removed nothing means a cycle, which only installed records can hold.
            // Drop the remaining edges so the next pass emits the rest in name order. Valueless
            // nodes (dependents outside the graph) go with them.
            if 'removedThisPass {
                for {
                    set moduleName = $order(pInvertedDependencyGraph(moduleName), 1, data)
                    quit:moduleName=""
                    set hasValue = $data(pInvertedDependencyGraph(moduleName)) # 2
                    kill pInvertedDependencyGraph(moduleName)
                    set:hasValue pInvertedDependencyGraph(moduleName) = data
                }
                continue
            }
            set removedThisPass = 0
            set moduleName = $order(pInvertedDependencyGraph(moduleName))
        }

        // If it has no remaining dependencies
        if $data(pInvertedDependencyGraph(moduleName)) < 10 {
            set $listbuild(repositoryName, versionString, deployed, platformVersion) = $get(pInvertedDependencyGraph(moduleName))
            // Create qualified module reference to add to list
            set moduleReference = ##class(%IPM.Storage.QualifiedModuleInfo).%New()
            set moduleReference.Name = moduleName
            set moduleReference.VersionString = versionString
            set moduleReference.ServerName = repositoryName
            set moduleReference.Deployed = deployed
            set moduleReference.PlatformVersion = platformVersion
            $$$ThrowOnError(orderedDependencyList.Insert(moduleReference))
            set removedThisPass = 1
            // Remove node from graph
            kill pInvertedDependencyGraph(moduleName)
            // Remove from all entries in graph
            set dependencyName = ""
            while 1 {
                set dependencyName = $order(pInvertedDependencyGraph(dependencyName))
                if (dependencyName = "") {
                    quit
                }
                zkill pInvertedDependencyGraph(dependencyName, moduleName)
            }
        }
    }
    return orderedDependencyList
}

/// Returns a $list of dev-mode module names ordered least-dependent-first: a module's
/// dependencies appear before it. Only dependency edges among the dev-mode set are
/// considered; unconnected modules keep their natural row order. Used by whole-namespace sync so each
/// module recompiles against dependencies already synced in the same run.
ClassMethod GetDevModeModulesInDependencyOrder() As %List
{
    // Dev-mode modules in row order (stable tiebreaker for modules with no ordering constraint).
    set result = ##class(%SQL.Statement).%ExecDirect(,
        "select Name from %IPM_Storage.ModuleItem where DeveloperMode = 1")
    if (result.%SQLCODE < 0) {
        throw ##class(%Exception.SQL).CreateFromSQLCODE(result.%SQLCODE, result.%Message)
    }
    kill devMode
    set rowOrder = ""
    while result.%Next(.sc) {
        $$$ThrowOnError(sc)
        set name = result.%Get("Name")
        set devMode(name) = ""
        set rowOrder = rowOrder _ $listbuild(name)
    }
    $$$ThrowOnError(sc)

    // Dependency edges restricted to the dev-mode set: dependsOn(modName, depName) = "".
    set depRes = ##class(%SQL.Statement).%ExecDirect(,
        "select ModuleItem->Name ModName, Dependencies_Name DepName from %IPM_Storage.ModuleItem_Dependencies")
    if (depRes.%SQLCODE < 0) {
        throw ##class(%Exception.SQL).CreateFromSQLCODE(depRes.%SQLCODE, depRes.%Message)
    }
    kill dependsOn
    while depRes.%Next(.sc) {
        $$$ThrowOnError(sc)
        set modName = depRes.%Get("ModName")
        set depName = depRes.%Get("DepName")
        if $data(devMode(modName)) && $data(devMode(depName)) {
            set dependsOn(modName, depName) = ""
        }
    }
    $$$ThrowOnError(sc)

    // Emit a module only once all its (dev-mode) dependencies are already emitted; repeat until
    // every module is placed. Each pass scans in row order so independent modules keep their
    // natural sequence.
    set ordered = ""
    kill emitted
    set remaining = $listlength(rowOrder)
    while remaining > 0 {
        set progress = 0
        set ptr = 0
        while $listnext(rowOrder, ptr, name) {
            continue:$data(emitted(name))
            set ready = 1
            set depName = ""
            for {
                set depName = $order(dependsOn(name, depName))
                quit:depName=""
                if '$data(emitted(depName)) {
                    set ready = 0
                    quit
                }
            }
            if ready {
                set ordered = ordered _ $listbuild(name)
                set emitted(name) = ""
                set remaining = remaining - 1
                set progress = 1
            }
        }
        if 'progress {
            // A dependency cycle within the dev-mode set would stall the loop. Install rejects
            // real cycles, so this is a safety net: emit the rest in row order and stop.
            set ptr = 0
            while $listnext(rowOrder, ptr, name) {
                continue:$data(emitted(name))
                set ordered = ordered _ $listbuild(name)
                set emitted(name) = ""
            }
            set remaining = 0
        }
    }
    quit ordered
}

ClassMethod CheckLicenseKey() As %Boolean
{
    // Limit the number of attempts in case this somehow ends up running in a non-interactive process.
    #define MaxTries 5
    set tValidLicense = ($system.License.GetKeyStatus() '= "Invalid")
    while ('tValidLicense) && $$$InProgrammerMode && ($increment(tTries) <= $$$MaxTries) {
        write !!,"Your system has no (valid) license key present"
        write !,"Copy a valid license key into "_$system.Util.ManagerDirectory()
        write !,"and then enter 'y' to activate it. Enter 'n' to continue without a license key, "
        write !,"or 'q' to quit."
        set tValue = 1
        set tResponse = ##class(%Library.Prompt).GetYesNo("Action >",.tValue,,$$$DisableHelpCharMask + $$$DisableBackupCharMask + $$$EnableQuitCharMask)
        if (tResponse '= $$$SuccessResponse) {
            $$$ThrowStatus($$$ERROR($$$GeneralError,"Installation cancelled due to lack of license key."))
        }
        if ('tValue) {
            // The user wants to keep going anyway.
            quit
        }

        // Try to activate the license.
        set tSC = $system.License.Upgrade()
        if $$$ISERR(tSC) {
            write !!,"ERROR activating license: ",!,$system.Status.GetErrorText(tSC)
        } else {
            write !,"License activated."
            set tValidLicense = 1
        }
    }
    quit tValidLicense
}

ClassMethod AddPackageMapping(
	pNamespace As %String,
	pMapping As %String,
	pFrom As %String,
	pSkipActivation As %Boolean = 0) As %Status
{
    set tSC = $$$OK
    try {
        if $$$ucase(pNamespace) = "%ALL" {
            set tSC = ..CreateAllNamespace()
            if $$$ISERR(tSC) {
                quit
            }
        }
        set tPrevNS = $namespace
        new $namespace
        set $namespace = "%SYS"
        if '##class(Config.MapPackages).Exists(pNamespace,pMapping) {
            set tProps("Database") = pFrom
            $$$ThrowOnError(##class(Config.MapPackages).Create(pNamespace,pMapping,.tProps,,$$$CPFSave))
            if 'pSkipActivation {
                new $namespace
                set $namespace = tPrevNS
                $$$ThrowOnError(..ActivateMappings(pNamespace))
            }
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

ClassMethod RemovePackageMapping(
	pNamespace As %String,
	pMapping As %String,
	pSkipActivation As %Boolean = 0,
	ByRef changed As %Boolean = 0) As %Status
{
    set sc = $$$OK
    set changed = 0
    try {
        set tPrevNS = $namespace
        new $namespace
        set $namespace = "%SYS"
        if ##class(Config.MapPackages).Exists(pNamespace,pMapping) {
            $$$ThrowOnError(##class(Config.MapPackages).Delete(pNamespace,pMapping,,$$$CPFSave))
            set changed = 1
            if 'pSkipActivation {
                new $namespace
                set $namespace = tPrevNS
                $$$ThrowOnError(..ActivateMappings(pNamespace))
            }
        }
    } catch e {
        set sc = e.AsStatus()
    }
    quit sc
}

ClassMethod AddRoutineMapping(
	pNamespace As %String,
	pMapping As %String,
	pType As %String = "ALL",
	pFrom As %String,
	pSkipActivation As %Boolean = 0) As %Status
{
    set tSC = $$$OK
    try {
        if $$$ucase(pNamespace) = "%ALL" {
            set tSC = ..CreateAllNamespace()
            if $$$ISERR(tSC) {
                quit
            }
        }
        set tPrevNS = $namespace
        new $namespace
        set $namespace = "%SYS"
        set pMapping = pMapping_$select(pType="ALL":"",1:"_"_pType)
        if '##class(Config.MapRoutines).Exists(pNamespace,pMapping) {
            set tProps("Database") = pFrom
            $$$ThrowOnError(##class(Config.MapRoutines).Create(pNamespace,pMapping,.tProps,,$$$CPFSave))
            if 'pSkipActivation {
                new $namespace
                set $namespace = tPrevNS
                $$$ThrowOnError(..ActivateMappings(pNamespace))
            }
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

ClassMethod RemoveRoutineMapping(
	pNamespace As %String,
	pMapping As %String,
	pType As %String = "ALL",
	pSkipActivation As %Boolean = 0,
	ByRef changed As %Boolean = 0) As %Status
{
    set sc = $$$OK
    set changed = 0
    try {
        set tPrevNS = $namespace
        new $namespace
        set $namespace = "%SYS"
        set pMapping = pMapping_$select(pType="ALL":"",1:"_"_pType)
        if ##class(Config.MapRoutines).Exists(pNamespace,pMapping) {
            $$$ThrowOnError(##class(Config.MapRoutines).Delete(pNamespace,pMapping,,$$$CPFSave))
            set changed = 1
            if 'pSkipActivation {
                new $namespace
                set $namespace = tPrevNS
                $$$ThrowOnError(..ActivateMappings(pNamespace))
            }
        }
    } catch e {
        set sc = e.AsStatus()
    }
    quit sc
}

ClassMethod AddGlobalMapping(
	pNamespace As %String,
	pMapping As %String,
	pFrom As %String,
	pSetCollation As %Boolean = 0,
	pSkipActivation As %Boolean = 0,
	ByRef pChanged As %Boolean = 0) As %Status
{
    set tSC = $$$OK
    try {
        if $$$ucase(pNamespace) = "%ALL" {
            set tSC = ..CreateAllNamespace()
            if $$$ISERR(tSC) {
                quit
            }
        }
        set tPrevNS = $namespace
        new $namespace
         set $namespace = "%SYS"
        if (pMapping [ ":(") {
            // 2008 has glo:(subs), 2009 has glo(subs)
            set pMapping=$piece(pMapping,":(")_"("_$piece(pMapping,":(",2,*)
        }

        if '##Class(Config.MapGlobals).Exists(pNamespace,pMapping) {
            set tProps("Database") = pFrom
            if pSetCollation {
                set tDB=##class(SYS.Database).%OpenId(##class(%Library.File).NormalizeDirectory($system.Util.InstallDirectory()_"mgr")_pFrom)
                if $isobject(tDB) {
                    set tProps("Collation") = tDB.NewGlobalCollation
                }
            }
            $$$ThrowOnError(##class(Config.MapGlobals).Create(pNamespace,pMapping,.tProps,,$$$CPFSave))
            if pSkipActivation {
                set pChanged = 1
            } else {
                new $namespace
                set $namespace = tPrevNS
                $$$ThrowOnError(..ActivateMappings(pNamespace))
            }
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

ClassMethod RemoveGlobalMapping(
	pNamespace As %String,
	pMapping As %String = "",
	pSkipActivation As %Boolean = 0,
	ByRef pChanged As %Boolean = 0) As %Status
{
    set tSC = $$$OK
    try {
        set tPrevNS = $namespace
        new $namespace
        set $namespace = "%SYS"
        if pMapping [ ":(" {
            // 2008 has glo:(subs), 2009 has glo(subs)
            set pMapping=$piece(pMapping,":(")_"("_$piece(pMapping,":(",2,999)
        }
        if ##class(Config.MapGlobals).Exists(pNamespace,pMapping) {
            $$$ThrowOnError(##class(Config.MapGlobals).Delete(pNamespace,pMapping,,$$$CPFSave))
            if pSkipActivation {
                set pChanged = 1
            } else {
                new $namespace
                set $namespace = tPrevNS
                $$$ThrowOnError(..ActivateMappings(pNamespace))
            }
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

ClassMethod CreateAllNamespace() As %Status
{
    new $namespace
    set $namespace = "%SYS"

    set ns = "%All"
    set tSC = $$$OK

    if ('##Class(Config.Namespaces).Exists(ns)) {
        set dbPrefix = $select($zversion["IRIS": "IRIS", 1: "CACHE")
        set Properties("Globals") = dbPrefix _ "TEMP"
        set Properties("Routines") = dbPrefix _ "TEMP"
        set tSC = ##Class(Config.Namespaces).Create(ns, .Properties)
        if ($$$ISERR(tSC)) {
            return tSC
        }
    }
    return tSC
}

/// Returns the Config.Databases key for a namespace's routines database.
ClassMethod GetRoutineDatabase(pNamespace As %String) As %String
{
    new $namespace
    set $namespace="%SYS"
    $$$ThrowOnError(##class(Config.Namespaces).Get(pNamespace, .nsProps))
    quit $get(nsProps("Routines"))
}

/// Returns the Config.Databases key for a namespace's globals database.
ClassMethod GetGlobalDatabase(pNamespace As %String) As %String
{
    new $namespace
    set $namespace="%SYS"
    $$$ThrowOnError(##class(Config.Namespaces).Get(pNamespace, .nsProps))
    quit $get(nsProps("Globals"))
}

ClassMethod GetRoutineDatabaseDir(pNamespace As %String) As %String
{
    quit ..GetDatabaseDirectory(..GetRoutineDatabase(pNamespace))
}

ClassMethod GetGlobalDatabaseDir(pNamespace As %String) As %String
{
    quit ..GetDatabaseDirectory(..GetGlobalDatabase(pNamespace))
}

/// Returns the normalized directory path of a registered database. Callers that need the
/// conventional path of a database that may not be registered must build it themselves.
ClassMethod GetDatabaseDirectory(pDatabase As %String) As %String
{
    new $namespace
    set $namespace="%SYS"
    $$$ThrowOnError(##class(Config.Databases).Get(pDatabase, .dbProps))
    quit ##class(%Library.File).NormalizeDirectory($get(dbProps("Directory")))
}

ClassMethod ActivateMappings(pNamespace = {$namespace}) As %Status [ Internal ]
{
    set tSC=$$$OK
    try {
        set tInterruptManager = ##class(%IPM.Utils.InterruptManager).%New()
        do tInterruptManager.DisableInterrupts()
        new $namespace
        set $namespace = "%SYS"
        $$$ThrowOnError(##class(Config.CPF).Write())
        $$$ThrowOnError(##class(Config.Map).MoveToActive())
        $$$ThrowOnError(##class(Config.Namespaces).Load(pNamespace))
    } catch ex {
        set tSC = ex.AsStatus()
    }
    quit tSC
}

/// Activate configuration changes for multiple namespaces in a single operation.
/// namespaces(ns)=1 for each namespace to activate.
ClassMethod PerformBatchActivation(
	ByRef namespaces,
	useTransactions As %Boolean = 1,
	verbose As %Boolean = 0) As %Status [ Internal ]
{
    set sc = $$$OK
    set initTLevel = $tlevel
    try {
        set interruptManager = ##class(%IPM.Utils.InterruptManager).%New()
        do interruptManager.DisableInterrupts()

        if useTransactions {
            tstart
        }

        new $namespace
        set $namespace = "%SYS"
        $$$ThrowOnError(##class(Config.CPF).Write())
        $$$ThrowOnError(##class(Config.Map).MoveToActive())

        set ns = ""
        for {
            set ns = $order(namespaces(ns))
            quit:(ns = "")
            if '##class(Config.Namespaces).Exists(ns) {
                if verbose {
                    write !, "Namespace "_ns_" does not exist; skipping activation."
                }
                continue
            }
            $$$ThrowOnError(##class(Config.Namespaces).Load(ns))
        }

        if useTransactions {
            tcommit
        }
    } catch ex {
        set sc = ex.AsStatus()
    }

    while ($tlevel > initTLevel) {
        trollback 1
    }

    quit sc
}

/// Copy a package from one namespace to another. This works whether or not the contents of
/// the package are deployed. <br />
/// This copies classes and include files in the package. <br />
ClassMethod CopyItemsInPackage(
	pPackage As %String,
	pFromNamespace As %String,
	pToNamespace As %String)
{
    #define CopyTempGlobal ^CacheTemp.CopyPercentItems
    if $extract(pPackage, "*") '= "." {
        set pPackage = pPackage_"."
    }

    new $namespace
    set $namespace = pFromNamespace

    // Create Studio project
    set project = ##class(%Studio.Project).%New()

    // Add classes to project
    set sc = project.AddItem(pPackage_"PKG")
    $$$ThrowOnError(sc)

    // Add include files to project
    set key = pPackage
    while 1 {
        set key = $order(^rINC(key))
        if (key = "") || ($extract(key, 1, $length(pPackage)) '= pPackage) {
            quit
        }
        set sc = project.AddItem(key_".INC")
        $$$ThrowOnError(sc)
    }

    // Deploy project to temp global
    kill $$$CopyTempGlobal
    set globalName = $name($$$CopyTempGlobal)
    set sc = project.DeployToGbl(globalName)
    $$$ThrowOnError(sc)

    // Switch to pToNamespace and import project
    set $namespace = pToNamespace
    set sc = ##class(%Studio.Project).InstallFromGbl(globalName)
    $$$ThrowOnError(sc)
}

/// This method exports items (classes, routines, etc.) and reloads it into a different namespace
/// The syntax for itemspec is the Name attribute in <Resource> tag and <Mapping> tag
ClassMethod CopyItems(
	itemspec,
	source,
	target,
	qspec)
{
    set tSC = $$$OK
    try {
        new $namespace
        set $namespace = target
        set tSC = ##class(%IPM.Utils.Module).ResolveItems(.itemlist,itemspec,source)
        quit:$$$ISERR(tSC)
        set filestream=##class(%FileCharacterStream).%New()
        do filestream.Write("")
        set tSC = $$exportItems(source,.itemlist,filestream.Filename) quit:$$$ISERR(tSC)
        set tSC = $system.OBJ.Load(filestream.Filename,"/nocompile/checkuptodate"_qspec)
        quit:$$$ISERR(tSC)
    } catch ex {
        set tSC = ex.AsStatus()
    }
    quit tSC
    ;
exportItems(namespace,itemlist,filename)
    new $namespace
    set $namespace = namespace
    quit $system.OBJ.Export(.itemlist,filename,"/nodisplay"_qspec)
}

/// This method resolves itemspec used by Name sttribute in <Resource> and <Mapping>
ClassMethod ResolveItems(
	itemlist,
	itemspec,
	namespace) As %Status
{
    set tSC = $$$OK
    try {
        new $namespace
        set $namespace = namespace
        kill itemlist
        set type = $piece(itemspec,".",*)
        if type="PKG" do getPackage(.itemlist,$piece(itemspec,".",1,*-1)) quit
        if $listfind($listbuild("CLS","MAC","INC"),type) set itemlist(itemspec) = "" quit
    } catch ex {
        set tSC = ex.AsStatus()
    }
    quit tSC
    ;
getPackage(itemlist,package)
    set pplen = $length(package,".")
    set class = package_"."
    for  {
        set class = $order(^oddDEF(class)) quit:class=""  quit:$piece(class,".",1,pplen)'=package
        set itemlist(class_".CLS") = ""
    }
    quit
    ;
}

/// This method enables I/O redirection (see EndCaptureOutput for retrieval). <var>pCookie</var> has the previous I/O redirection info.
ClassMethod BeginCaptureOutput(Output pCookie As %String) As %Status [ ProcedureBlock = 0 ]
{
    new tSC,e

    #dim tSC As %Status = $$$OK
    #dim e As %Exception.AbstractException

    try {
        #; This facility is not re-entrant
        if $data(^||%capture) set tSC=$$$ERROR($$$GeneralError,"Capture Already Active") quit

        #; If re-direction is already active
        if $zutil(82,12) {
            #; Retain the name of the re-directed routine
            set pCookie=$$$CurrentRedirectionHandlerRoutine
        } else {
            set pCookie=""
        }

        #; Use THIS routine for redirection
        use $io::("^"_$zname)

        #; Switch redirection on
        do $zutil(82,12,1)

        kill ^||%capture

    } catch (e) {
    set tSC=e.AsStatus()
    }
    quit tSC

   #; Internal Entry points for device re-direction
rstr(sz,to) [rt] public {
    new rt set vr="rt"
    set rd=$zutil(82,12,0)
    set:$data(sz) vr=vr_"#"_sz set:$data(to) vr=vr_":"_to
    read @vr
    do:$data(to) $zutil(96,4,$test)
    do $zutil(82,12,rd)
    quit rt
  }
wchr(s)public { do write($char(s)) }
wff() public { do write($char(12)) }
wnl() public {
    if '$data(^||%capture(0)) set ^||%capture(0)=1,^(1)=""
    set ^||%capture($increment(^||%capture(0)))=""
  }
wstr(s) public { do write(s) }
wtab(s) public { do write($justify("",s-$x)) }
write(s) public {
    set lf=$find(s,$char(10))
    while lf {
        do write($extract(s,1,lf-2)),wnl()
        set s=$extract(s,lf,*)
        set lf=$find(s,$char(10))
    }
    set lno=$get(^||%capture(0)) set:lno="" lno=1,^||%capture(0)=1
    set ^||%capture(lno)=$get(^||%capture(lno))_$translate(s,$char(13))
  }
}

/// This method captures the output from a program and delivers it as an array of lines
ClassMethod EndCaptureOutput(
	pCookie As %String,
	Output pText) As %Status
{
    #dim tLast,tKey,tValue As %String

    // If this routine was nested within another chained capture, the correct I/O handler is restored. In the case that the chained capture is no longer active, the chained capture routine's prior I/O handler needs to be reinstated
    if pCookie = $get($$$IPMLogCapture("chainedCaptureIOHandler"), -1) {
        if '$get($$$IPMLogCapture("active")) {
            // The chained log capture ended while this capture was on top, so restore the handler it replaced
            set tPriorIOHandler = $get($$$IPMLogCapture("priorIOHandler"))
            if tPriorIOHandler'="" {
                use $io::("^"_tPriorIOHandler)
            } else {
                do ##class(%Device).ReDirectIO(0)
                use $io::("")
            }
            kill $$$IPMLogCapture
        } else {
            // The chained log capture is still active, so hand output back to it
            use $io::("^"_pCookie)
        }
    } elseif pCookie'="" {
        // Use the original redirected routine
        use $io::("^"_pCookie)
    } else {
        // Otherwise switch redirection off
        do $zutil(82,12,0)
        // Explicitly clear the Device Mnemonic Routine to avoid test isolation issues
        use $io::("")
    }

    try {
        set tLast=$get(^||%capture(0),0)
        for tKey=1:1:tLast-1 {
            set pText($increment(pText)) = ^||%capture(tKey)
        }
        if tLast,^||%capture(tLast)'="" {
            set pText($increment(pText)) = ^||%capture(tLast)
        }
    } catch {
        set pText($increment(pText)) = "Capture error: "_$zerror
    }

    kill ^||%capture

    quit $$$OK
}

Query OrphanedResources(
	pNamespace As %String = {$namespace},
	pType As %String = "") As %Query(ROWSPEC = "Name:%String") [ SqlProc ]
{
}

ClassMethod OrphanedResourcesExecute(
	ByRef qHandle As %Binary,
	pNamespace As %String = {$namespace},
	pType As %String = "") As %Status
{
    set tSC = $$$OK
    try {
        set tFilter = $case(pType,"":"",:"*."_pType)
        // (Spec,Dir,OrderBy,SystemFiles,Flat,NotStudio=0,ShowGenerated=1,Filter,RoundTime=0,Mapped=1)
        set tResult = ##class(%Library.RoutineMgr).StudioOpenDialogFunc(tFilter,1,1,0,1,,0,,,0)
        if (tResult.%SQLCODE < 0) {
            set tSC = $$$ERROR($$$SQLCode,qHandle.%SQLCODE,qHandle.Message)
        }
        while tResult.%Next(.tSC) {
            if $$$ISERR(tSC) {
                quit
            }

            set tName = tResult.%Get("Name")
            if '$isobject(##class(%IPM.ExtensionBase.Utils).FindHomeModule(tName)) {
                set ^||%IPM.OrphanedResources($increment(^||%IPM.OrphanedResources)) = $listbuild(tName)
            }
        }
        set qHandle=""
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

ClassMethod OrphanedResourcesFetch(
	ByRef qHandle As %Binary,
	ByRef Row As %List,
	ByRef AtEnd As %Integer = 0) As %Status [ PlaceAfter = OrphanedResourcesExecute ]
{
    set tSC = $$$OK
    try {
        set qHandle = $order(^||%IPM.OrphanedResources(qHandle),1,tData)
        if (qHandle = "") {
            set AtEnd = 1
        } else {
            set Row = tData
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

ClassMethod OrphanedResourcesClose(ByRef qHandle As %Binary) As %Status [ PlaceAfter = OrphanedResourcesExecute ]
{
    kill ^||%IPM.OrphanedResources
    quit $$$OK
}

/// Helper method to see if <var>pNamespace</var> has <var>pModule</var> (a module name) installed.
/// Returns false if the module is not installed (which may be because the namespace does not exist).
ClassMethod NamespaceHasModule(
	pNamespace As %String,
	pModuleName As %String) As %Boolean
{
    set tModuleExists = 0
    new $namespace
    try {
        set $namespace = pNamespace // This might fail.
        set tModuleExists = ##class(%IPM.Storage.Module).NameExists(pModuleName)
    } catch e {
        // Ignore - this means the namespace does not exist.
    }
    quit tModuleExists
}

/// Short-term approach to lock a module's dependencies within the module manifest (rather than using a separate file).
ClassMethod LockWithCurrentDependencies(pModuleName As %String) As %Status
{
    set tSC = $$$OK
    set tInitTLevel = $tlevel
    try {
        tstart
        set tModule = ##class(%IPM.Storage.Module).NameOpen(pModuleName,,.tSC)
        $$$ThrowOnError(tSC)

        set tSC = tModule.BuildDependencyGraph(.tGraph,,,,,,,,1)
        $$$ThrowOnError(tSC)

        // Build map of dependency name to position in module's dependencies
        set tDepKey = ""
        for {
            set tDependency = tModule.Dependencies.GetNext(.tDepKey)
            if (tDepKey = "") {
                quit
            }
            set tDepMap(tDependency.Name) = tDepKey
        }

        // Add dependencies or update their versions as needed
        set tModuleName = ""
        for {
            set tModuleName = $order(tGraph(tModuleName),1,tData)
            if (tModuleName = "") {
                quit
            }
            set tVersion = $listget(tData,3)
            if $data(tDepMap(tModuleName),tDependencyKey) {
                // Lock down version.
                write !,"Locking dependency: ",tModuleName," ",tVersion
                set tModule.Dependencies.GetAt(tDependencyKey).VersionString = tVersion
            } else {
                // Add new dependency for unlisted transitive dependency.
                write !,"Adding dependency: ",tModuleName," ",tVersion
                set tNewDependency = ##class(%IPM.Storage.ModuleReference).%New()
                set tNewDependency.Name = tModuleName
                // Copy the actual version string (a semantic version) into the module manifest dependency's version string (a semantic version expression)
                // A semantic version is also a valid semantic version expression, but not vice versa.
                set tNewDependency.VersionString = tVersion
                $$$ThrowOnError(tModule.Dependencies.Insert(tNewDependency))
            }
        }

        $$$ThrowOnError(tModule.%Save())

        // Use the API to update the module manifest on disk from the updated persistent object
        set tStatus = ..ExportDocumentForObject(tModule,.tSourceControlOutput)

        // Always show any output (before checking tStatus)
        for tLine=1:1:$get(tSourceControlOutput) {
            write !,$get(tSourceControlOutput(tLine))
        }
        $$$ThrowOnError(tStatus)
        tcommit
    } catch e {
        set tSC = e.AsStatus()
    }
    while ($tlevel > tInitTLevel) {
        trollback 1
    }
    quit tSC
}

/// Creates (or updates) an include file with name <var>pName</var> and contents in an indexed
/// subscripted array <var>pLineArray</var>. <br />
/// @Argument	pName		Name of include file. <br />
/// @Argument	pLineArray	Subscripted array whose keys are indices and values correspond to
/// lines in the include file. The top level node should have the number of lines. <br />
ClassMethod CreateOrUpdateIncludeFile(
	pName As %String,
	ByRef pLineArray As %String)
{
    // Create include file
    set routine = ##class(%Library.Routine).%New(pName_".INC")
    // Write lines
    for i = 1:1:$get(pLineArray) {
        $$$ThrowOnError(routine.WriteLine(pLineArray(i)))
    }
    // Save the routine
    $$$ThrowOnError(routine.Save())
}

ClassMethod ConvertW3CToTimestampUTC(pDateTime As %String) As %TimeStamp
{
    set date = $piece(pDateTime, "T", 1)
    set time = $piece(pDateTime, "T", 2)

    // Validation
    set containsPlus = ($find(time, "+") > 0)
    set containsMinus = ($find(time, "-") > 0)
    set containsZ = ($find(time, "Z") > 0)
    if ((containsPlus + containsZ + containsMinus) > 1) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "Invalid time format. Cannot contain multiple timezone offset formats"))
    }
    if ((containsPlus + containsZ + containsMinus) = 0) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "Invalid time format. Missing timezone offset"))
    }

    set parsedTime = ""
    set dateAdd = ""

    // Obtain UTC time
    if containsZ {
        set parsedTime = $extract(time, 1, *-1)
    } else {
        set operator = $case(containsPlus, 1: "+", : "-")

        set absTime = $piece(time, operator, 1)
        set offset = $piece(time, operator, 2)
        set $listbuild(offsetHours, offsetMinutes) = $listfromstring(offset, ":")
        set offsetHours = "-"_operator_offsetHours
        set offsetMinutes = "-"_operator_offsetMinutes
        set $listbuild(hours, minutes, seconds) = $listfromstring(absTime, ":")

        set computedMinutes = minutes + offsetMinutes
        set netMinutes = computedMinutes#60
        set hoursAdd = $case((computedMinutes < 0), 1: -1, : $case((computedMinutes >= 60), 1: 1, : 0))
        set computedHours = (hours + offsetHours + hoursAdd)
        set netHours = computedHours#24
        set dateAdd = $case((computedHours < 0), 1: -1, : $case((computedHours >= 24), 1: 1, : 0))

        // Add padding of 0's if needed
        if ($length(netHours) = 1) {
            set netHours = "0"_netHours
        }
        if ($length(netMinutes) = 1) {
            set netMinutes = "0"_netMinutes
        }

        set parsedTime = netHours_":"_netMinutes_":"_seconds
    }
    set dateTime = date_" "_parsedTime
    if (dateAdd '= "") {
        // Adjust date
        set dateTime = $system.SQL.DATEADD("day", dateAdd, dateTime)
    }
    return dateTime
}

ClassMethod ConvertTimestampUTCToW3C(pDateTime As %TimeStamp) As %String
{
    set date = $piece(pDateTime, " ", 1)
    set time = $piece(pDateTime, " ", 2)
    return date_"T"_time_"Z"
}

ClassMethod GetInstallerProperties(
	pClass As %String = "",
	pExcept As %String = "") [ PublicList = (tExcept, tClass) ]
{
    set tExcept = pExcept
    if '$listvalid(pExcept) {
        set tExcept = $listfromstring(pExcept)
    }
    set tClass = "%Installer."_pClass
    set tRes = ##class(%SQL.Statement).%ExecDirect(,
        "SELECT LIST(Name) FROM %Dictionary.PropertyDefinition "_
        "WHERE Parent = :tClass AND (:tExcept IS NULL OR Name NOT %INLIST :tExcept) "_
        "ORDER BY SequenceNumber")
    do tRes.%Next()
    set res = tRes.%GetData(1)
    quit tRes.%GetData(1)
}

/// Copied from %Net.Remote.Utility:RunCommandViaCPIPE and modified slightly to fit these purposes:
/// Run a command using $ZF(-1) and an external temporary file to store the command output. <br>
/// If <var>pDeleteTempFile</var> is 0 (false), the temporary file is not deleted; in this case, it is up to the caller to delete it when done with it.
ClassMethod RunCommandViaZF(
	pCmd As %String,
	Output pLogOutput,
	Output pErrOutput,
	pTimeout As %Integer = 10,
	Output pRetCode As %String,
	pArgs... As %String) As %Status
{
    set tSC = $$$OK
    set pRetCode = ""
    set IO = $io
    set ZEOFMode = $zutil(68,40,1)

    try {
        set tFile = ##class(%File).TempFilename("txt")
        if tFile="" set tSC = $$$ERROR($$$ObjectScriptError, "Failed to obtain a temporary file name") quit
        set tErrFile = ##class(%File).TempFilename("txt")
        if tErrFile="" set tSC = $$$ERROR($$$ObjectScriptError, "Failed to obtain a temporary file name") quit
        if $system.Version.GetBuildOS()="VMS" {
            set pRetCode = $zf(-1,pCmd,tFile)
        } else {
            set:pCmd[" 2>&1" pCmd = $piece(pCmd,"2>&1",1)
            set pRetCode = $zf(-1,pCmd_" > "_tFile_" 2> "_tErrFile)
        }

        $$$ThrowOnError(..GetFileLines(tFile,.pLogOutput))
        $$$ThrowOnError(..GetFileLines(tErrFile,.pErrOutput))
    } catch (ex) {
        set tSC = ex.AsStatus()
    }

    if 'ZEOFMode do $zutil(68,40,0) // Restore ZEOF mode
    use IO

    quit tSC
}

/// Run command with $ZF(-100) <br />
/// <var>pCwd</var> - Working folder<br/ >
/// <var>pCmd</var> - $ListBuild for command with arguments<br/ >
/// <var>pLogOutput</var> - Pass filename or stream object, to get all output, empty string to ignore and have output from command in default output<br/ >
/// <vr>pErrOutput</var> - if not specified, gets the value from pLogOutput<br/ >
/// <vr>pRetCode</var> - Code returned by OS<br/ >
ClassMethod RunCommand(
	pCwd As %String = "",
	pCmd As %List = "",
	ByRef pLogOutput As %Stream.Object,
	ByRef pErrOutput As %Stream.Object,
	Output pRetCode As %String) As %Status
{
    if (pCmd="") || ('$listvalid(pCmd)) || ($listget(pCmd) = "") {
        quit $$$ERROR($$$GeneralError,"Wrong command.")
    }
    if (pCwd="") && '##class(%File).DirectoryExists(pCwd) {
        quit $$$ERROR($$$GeneralError,"Working folder does not exists or inaccessible.")
    }
    set tSC = $$$OK
    try {
        set currentDirectory = ##class(%SYSTEM.Process).CurrentDirectory(pCwd)
        set flags = ""
        set cmd = $listget(pCmd)
        set args = 0
        for i = 2:1:$listlength(pCmd) {
            set args($increment(args)) = $listget(pCmd, i)
        }
        if '$data(pLogOutput),$data(pErrOutput) {
            set pLogOutput = pErrOutput
        }
        set stdout = ..GetFilename4Output(.pLogOutput, .stdoutTmp)
        set stderr = ..GetFilename4Output(.pErrOutput, .stderrTmp)
        if stdout '= "", stderr = "" {
            set stderr = stdout
        }
        if stdout '= "" {
            set flags = flags _ "/STDOUT=""" _ stdout _ """"
        }
        if stderr '= "" {
            set flags = flags _ "/STDERR=""" _ stderr _ """"
        }
        set pRetCode = $zf(-100, flags, cmd, args...)
        $$$ThrowOnError(..ReadFileToStream(stdout, .pLogOutput, $get(stdoutTmp)))
        $$$ThrowOnError(..ReadFileToStream(stderr, .pErrOutput, $get(stderrTmp)))

        if (pRetCode'=0) {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Running os command '"_$listtostring(pCmd, " ")_"' failed with return code: "_pRetCode))
        }
    } catch (ex) {
        set tSC = ex.AsStatus()
    }
    if $get(currentDirectory)'="" {
        do ##class(%SYSTEM.Process).CurrentDirectory(currentDirectory)
    }
    quit tSC
}

/// Runs an OS command and logs each line of its output as it is produced, and returns the exit code of the command.
/// Throws an error if the command cannot be started or its exit code is unavailable.
/// @Argument command			$List of the executable followed by its arguments.
/// @Argument outputStream		Stream that receives every line of output.
/// @Argument currentWorkingDir	Working directory to run the command in. Defaults to the current directory.
/// @Argument writeToTerminal	Boolean; if 1 then writes each line to the terminal in addition to the log file regardless of command verbosity.
/// @Argument mergeStderr		Include stderr in the output. A command pipe only reads stdout and runs the command without a shell, so this runs the command through sh on Unix and cmd.exe on Windows.
ClassMethod RunCommandAndStreamToLog(
	command As %List,
	ByRef outputStream As %Stream.TmpCharacter,
	currentWorkingDir As %String = "",
	writeToTerminal As %Boolean = 0,
	mergeStderr As %Boolean = 0) As %Integer [ Internal ]
{
    set outputStream.LineTerminator = $char(10)

    set device = "|CPIPE|RunCommandAndStreamToLog"
    set io = $io
    set oldDirectory = ""
    if currentWorkingDir '= "" {
        set oldDirectory = ##class(%SYSTEM.Process).CurrentDirectory(currentWorkingDir)
    }
    // SetZEOF(1) disables the <ENDOFFILE> error and returns the prior ZEOF state
    set oldZEOF = $system.Process.SetZEOF(1)
    set exitCode = ""
    set exception = ""
    try {
        if mergeStderr && $$$isWINDOWS {
            // The classic form of CPIPE passes cmd.exe the command line as written, with no re-quoting of arguments
            open device:(..GetWindowsCommandLineWithStderr(command):"R"):10
        } else {
            set executable = ..GetPipeExecutableAndArguments(command, mergeStderr, .args)
            open device:(/COMMAND=executable:/ARGS=args...:"R"):10
        }
        if '$test {
            $$$ThrowStatus($$$ERROR($$$GeneralError, $$$FormatText("Unable to start command '%1'", $listtostring(command, " "))))
        }
        for {
            use device
            read line
            set atEnd = ($zeof = -1)
            // Switch back so logging doesn't go to the command pipe
            use io
            if (line '= "") || 'atEnd {
                do ..LogCommandOutputLine(line, outputStream, writeToTerminal)
            }
            if atEnd {
                quit
            }
        }
        // PipeExitCode() returns "" while the process is still exiting after its output ends, so wait for it for up to 10 seconds
        for attempt = 1:1:100 {
            set exitCode = $system.Process.PipeExitCode(device, .exitCodeStatus)
            if exitCode '= "" {
                quit
            }
            hang 0.1
        }
        if exitCode = "" {
            $$$ThrowStatus($$$EMBEDSC($$$ERROR($$$GeneralError, $$$FormatText("Unable to get the exit code of command '%1'", $listtostring(command, " "))), exitCodeStatus))
        }
    } catch ex {
        set exception = ex
    }
    close device
    use io
    do $system.Process.SetZEOF(oldZEOF)
    if oldDirectory '= "" {
        do ##class(%SYSTEM.Process).CurrentDirectory(oldDirectory)
    }
    if $isobject(exception) {
        throw exception
    }
    return exitCode
}

/// Returns the executable to open a command pipe with, and builds the arguments to pass it in args.
/// With mergeStderr on Unix the command runs through sh so that 2>&1 applies. Otherwise it runs directly.
/// Merging stderr on Windows is handled in <method>GetWindowsCommandLineWithStderr</method>.
/// @Argument command		$List of the executable followed by its arguments.
/// @Argument mergeStderr	Whether stderr is merged into stdout.
/// @Argument args			Receives the arguments, subscripted from 1, with args holding the count.
ClassMethod GetPipeExecutableAndArguments(
	command As %List,
	mergeStderr As %Boolean,
	Output args) As %String [ Internal, Private ]
{
    kill args
    set args = 0
    if mergeStderr {
        // "$0" is the executable and "$@" the remaining arguments, so no quoting is needed
        set args($increment(args)) = "-c"
        set args($increment(args)) = "exec ""$0"" ""$@"" 2>&1"
        for i = 1:1:$listlength(command) {
            set args($increment(args)) = $listget(command, i)
        }
        return "/bin/sh"
    }
    for i = 2:1:$listlength(command) {
        set args($increment(args)) = $listget(command, i)
    }
    return $listget(command)
}

/// Returns a cmd.exe command line that runs command with stderr merged into stdout.
/// /S makes cmd.exe strip only the outer quotes, so the quoted elements inside are kept.
/// @Argument command	$List of the executable followed by its arguments.
ClassMethod GetWindowsCommandLineWithStderr(command As %List) As %String [ Internal, Private ]
{
    return "cmd.exe /S /C """ _ ..FormatCommandAsWindowsCmdLine(command) _ " 2>&1"""
}

/// Returns command as a cmd.exe command line, with each element in double quotes.
/// Backslashes at the end of an element are doubled so that they do not escape the closing quote.
/// Throws an error if an element contains a double quote, which cannot be quoted reliably for cmd.exe.
/// cmd.exe still expands %VAR% inside quotes, so elements must not contain it.
/// @Argument command	$List of the executable followed by its arguments.
ClassMethod FormatCommandAsWindowsCmdLine(command As %List) As %String [ Internal, Private ]
{
    set commandLine = ""
    for i = 1:1:$listlength(command) {
        set element = $listget(command, i)
        if element [ """" {
            $$$ThrowStatus($$$ERROR($$$GeneralError, $$$FormatText("Unable to quote '%1' for cmd.exe because it contains a double quote", element)))
        }
        set numTrailingBackslashes = $length(element) - $length($zstrip(element, ">", "\"))
        for j = 1:1:numTrailingBackslashes {
            set element = element _ "\"
        }
        set commandLine = commandLine _ $select(i = 1: "", 1: " ") _ """" _ element _ """"
    }
    return commandLine
}

/// Logs one line of command output and appends it to the output stream.
/// @Argument line	The line of output. Trailing whitespace and control characters are removed.
/// @Argument outputStream	Stream the line is appended to.
/// @Argument writeToTerminal	Also write the line to the terminal regardless of verbosity.
ClassMethod LogCommandOutputLine(
	line As %String,
	outputStream As %Stream.TmpCharacter,
	writeToTerminal As %Boolean) [ Internal, Private ]
{
    set line = $zstrip(line, ">WC")
    set level = $$$Info
    if $extract($zstrip(line, "<W"), 1, 5) = "ERROR" {
        set level = $$$Error
    }
    $$$ThrowOnError(outputStream.WriteLine(line))
    $$$LogLine(line, level, writeToTerminal)
}

/// Runs `pip install` into target. pipArgs is the argument $list following
/// the pip caller, starting with "install"; -t is inserted after it, so a -t
/// in pipArgs takes precedence.
ClassMethod PipInstall(
	pipArgs As %List,
	target As %String,
	quiet As %Boolean = 0,
	verbose As %Boolean = 0,
	cwd As %String = "",
	ByRef params) As %Status
{
    set sc = $$$OK
    try {
        // A trailing or repeated space in a flag string yields an empty argument, which pip rejects as a requirement
        set args = ""
        for i = 1:1:$listlength(pipArgs) {
            set arg = $listget(pipArgs, i)
            set:arg'="" args = args _ $listbuild(arg)
        }

        set args = $listbuild($listget(args, 1), "-t", target) _ $list(args, 2, *)
        set command = ##class(%IPM.Lifecycle.Base).ResolvePipCaller(.params) _ args
        $$$LogLine("Running the following command:")
        $$$RedirectOutputToLog(,zwrite command)

        set pipOutput = ##class(%Stream.TmpCharacter).%New()
        set exitCode = ..RunCommandAndStreamToLog(command, .pipOutput, cwd, 'quiet, 1)
        if exitCode '= 0 {
            if quiet {
                // pip's own diagnostics are what explains a failed install, so let them through the suppression
                do pipOutput.Rewind()
                while 'pipOutput.AtEnd {
                    write !,pipOutput.ReadLine()
                }
            }
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Running os command '" _ $listtostring(command, " ") _ "' failed with return code: " _ exitCode))
        }

        // On Windows, pip stages the install in a directory Python creates with a protected ACL, and each entry it moves into target keeps that ACL
        if $$$isWINDOWS {
            try {
                do ..ResetProtectedPermissions(target, verbose)
            } catch ex {
                write !,$$$FormattedLine($$$Yellow, $$$FormatText("WARNING: Unable to reset the permissions of Python packages in %1. They may be unreadable to other users. %2", target, ex.DisplayString())),!
            }
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// Makes each top-level entry of directory that has a protected ACL, and everything under it,
/// inherit its permissions from directory. Windows only.
/// Resetting every entry takes seconds on each pip install into a large directory, so only the protected entries are reset.
ClassMethod ResetProtectedPermissions(
	directory As %String,
	verbose As %Boolean = 0) [ Internal ]
{
    // An empty directory would list and reset the process's current directory instead
    if (directory = "") || '##class(%File).DirectoryExists(directory) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "Directory does not exist: " _ directory))
    }
    set aclFile = ##class(%File).TempFilename("txt")
    set sc = $$$OK
    try {
        // Keep icacls' progress messages out of the terminal. /Q drops the line per file, which /reset /T would write for every file in a package.
        set output = ##class(%Stream.TmpCharacter).%New()

        // Find the entries with a protected ACL
        // With /C, an entry this process cannot read fails on its own and the others are still listed, so reset those regardless.
        set sc = ..RunCommand(, $listbuild("icacls", ##class(%File).NormalizeFilename("*", directory), "/save", aclFile, "/C", "/Q"), .output)
        // Only when verbose, since /T below can fail on every file in a package
        if $$$ISERR(sc) && verbose {
            write !
            do output.OutputToDevice()
        }

        // /save writes each entry as a line with its name, then a line with its ACL in SDDL, such as "D:P(A;OICI;FA;;;SY)...", whatever the system language
        set aclStream = ##class(%Stream.FileCharacter).%New()
        set aclStream.TranslateTable = "UnicodeLittle"
        // icacls ends lines with CRLF, whatever the system default for streams is
        set aclStream.LineTerminator = $char(13,10)
        $$$ThrowOnError(aclStream.LinkToFile(aclFile))
        while 'aclStream.AtEnd {
            set name = aclStream.ReadLine()
            set sddl = aclStream.ReadLine()
            // An empty name would resolve to directory itself
            continue:(name = "")
            // The flags between "D:" and the first ACE include "P" when the ACL is protected from inheritance
            continue:($piece($piece(sddl, "D:", 2), "(") '[ "P")

            // Reset the protected entry
            set entry = ##class(%File).NormalizeFilename(name, directory)
            write:verbose !,"Resetting permissions of ",entry
            // /reset replaces the ACL with the inherited one, /T does the same for everything under entry, and /C carries on past any that fail
            set resetStatus = ..RunCommand(, $listbuild("icacls", entry, "/reset", "/T", "/C", "/Q"), .output)
            if $$$ISERR(resetStatus) && verbose {
                write !
                do output.OutputToDevice()
            }
            set sc = $$$ADDSC(sc, resetStatus)
        }
    } catch ex {
        set sc = $$$ADDSC(sc, ex.AsStatus())
    }
    // Release the file before deleting it
    set aclStream = ""
    // Result ignored, since a leftover temp file is harmless
    do ##class(%File).Delete(aclFile)
    $$$ThrowOnError(sc)
}

ClassMethod GetFilename4Output(
	pOutput As %Stream.Object,
	Output pAsTemporary = 0) As %String
{
    if '$data(pOutput) {
        quit ""
    }
    set filename = ##class(%Library.Device).GetNullDevice()
    if $isobject(pOutput),pOutput.%IsA("%Stream.Object") {
        do pOutput.Clear()
        if pOutput.%IsA("%Stream.FileBinary") {
            set filename = pOutput.Filename
        } else {
            set filename = ##class(%File).TempFilename()
            set pAsTemporary = 1
        }
    } elseif '$isobject(pOutput) && (pOutput'="") && ##class(%File).DirectoryExists(##class(%File).GetDirectory(pOutput)) {
        set filename = pOutput
    }
    quit filename
}

ClassMethod ReadFileToStream(
	pFileName As %String = "",
	ByRef pOutput As %Stream.Object,
	pDeleteAfter As %Boolean = 0) As %Status
{
    if (pFileName="") || (pFileName=##class(%Library.Device).GetNullDevice()) {
        quit $$$OK
    }
    if '$data(pOutput) || '$isobject(pOutput) || (pFileName = pOutput) {
        quit $$$OK
    }
    if pOutput.%IsA("%Stream.FileBinary") && (pOutput.Filename = pFileName) {
        quit $$$OK
    }
    set tStream = $select(pOutput.IsCharacter(): ##class(%Stream.FileCharacter).%New(), 1: ##class(%Stream.FileBinary).%New())
    $$$QuitOnError(tStream.LinkToFile(pFileName))
    $$$QuitOnError(pOutput.CopyFrom(tStream))
    if pDeleteAfter {
        do ##class(%File).Delete(pFileName)
    }
    quit $$$OK
}

ClassMethod GetFileLines(
	pFileName As %String,
	Output pOutput) As %Status [ Internal, Private ]
{
    set tSC = $$$OK
    try {
        kill pOutput
        close pFileName
        open pFileName:("RS"):5
        if '$test {
            set tSC = $$$ERROR($$$ObjectScriptError, "Failed to open temporary file '"_pFileName_"'") quit
        }
        set TooMuch = 0
        use pFileName
        for {
            // Keep reading through end of file; save only first 32,000 characters
            set tLine = "" read tLine:1
            if '$test && (tLine=$char(-1)) quit  // Exit by timeout
            if $length(tLine)<32000 {
                set pOutput($increment(pOutput)) = tLine
            } else {
                set pOutput($increment(pOutput)) = $extract(tLine,1,32000)_" (more...)"
            }
            if ($zeof=-1) quit  // Exit by EOF
        }
        close pFileName:"D"
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

/// Evaluates an expression in a provided string. <br />
/// These special expressions are case-insensitive. <br />
/// Current valid expressions:
/// <ul>
/// 	<li>{$namespace} - the current namespace. </li>
/// 	<li>{$ns} - the current namespace. </li>
/// 	<li>{$namespaceLower} - the current namespace in lower case. </li>
/// 	<li>{$namespaceRoutineDB} - the default routines database for the current namespace. </li>
/// 	<li>{$namespaceGlobalsDB} - the default globals database for the current namespace. </li>
/// 	<li>{$installDir} - the instance's install directory </li>
/// 	<li>{$dataDir} - the instance's data directory </li>
/// 	<li>{$mgrDir} - the instance's mgr directory. </li>
/// 	<li>{$cspDir} - the instance's root CSP directory. </li>
/// 	<li>{$binDir} - the instance's bin directory.</li>
/// 	<li>{$libDir} - the instance's lib directory.</li>
/// 	<li>{$webroot} - the instance's constructed url with host and port (e.g. http://123.45.678.90:52773/) </li>
/// 	<li>{$dbrole} - (deprecated in favor of {$globalsDbRole}) the current namespace's globals database role</li>
/// 	<li>{$globalsDbRole} - the current namespace's globals database role, functionally equivalent to {$dbrole} in legacy packages.</li>
/// 	<li>$$$macros - triple dollars ($$$) followed immediately by alphanumeric string will be substituted with corresponding macro value. If the macro is undefined on the instance, will return null ("") </li>
/// </ul>
/// For backward compatibility, supporting both ${var} and {$var}
ClassMethod %EvaluateSystemExpression(pString As %String) As %String [ Internal ]
{
    if (pString '[ "{") {
        return pString
    }
    set result = pString
    do ..GetDatabaseInfoForNamespace($namespace, .properties)
    set result = ..%RegExReplace(result,"namespace", $namespace)

    set result = ..%RegExReplace(result, "ns", $namespace)

    set result = ..%RegExReplace(result, "namespaceLower", $zconvert($namespace,"L"))

    set result = ..%RegExReplace(result, "namespaceRoutineDB", $get(properties("Routines")))

    set result = ..%RegExReplace(result, "namespaceGlobalsDB", $get(properties("Globals")))

    set installDir = $system.Util.InstallDirectory()
    set result = ..%RegExReplace(result,"installDir", installDir)

    set dataDir = $system.Util.DataDirectory()
    set result = ..%RegExReplace(result,"dataDir", dataDir)

    set mgrDir = ##class(%Library.File).ManagerDirectory()
    set result = ..%RegExReplace(result,"mgrDir", mgrDir)

    set cspDir = ##class(%Library.File).NormalizeDirectory($system.Util.InstallDirectory()_"csp")
    set result = ..%RegExReplace(result,"cspDir", cspDir)

    set binDir = $system.Util.BinaryDirectory()
    set result = ..%RegExReplace(result, "binDir", binDir)

    set libDir = ##class(%Library.File).NormalizeDirectory($system.Util.InstallDirectory()_"lib")
    set result = ..%RegExReplace(result, "libDir", libDir)

    do ##class(%Studio.General).GetWebServerPort(,,,.urlRoot)
    set result = ..%RegExReplace(result, "webroot", urlRoot)

    if '$get($$$DeprecationWarned("<expression>", "dbrole")) && ((result [ "${dbrole}") || (result [ "{$dbrole}")) {
        set $$$DeprecationWarned("<expression>", "dbrole") = 1
        $$$LogLine("The {$dbrole}/${dbrole} expression is deprecated. Please contact package developer to use {$globalsDbRole} instead.", $$$Warning, 1)
    }
    set dbRole = ..GetDatabaseRole()
    set result = ..%RegExReplace(result, "dbrole", dbRole)
    set result = ..%RegExReplace(result, "globalsDbRole", dbRole)

    return result
}

ClassMethod %EvaluateMacro(pString As %String) As %String [ Internal ]
{
    if pString '[ "$$$" {
        return pString // Return early for efficiency
    }
    set tString = pString
    set tPattern = "\$\$\$[a-zA-Z0-9]+"
    set tMatch = ##class(%Regex.Matcher).%New(tPattern, tString)
    while tMatch.Locate() {
        set group = tMatch.Group
        set macroVal = ..EvaluateMacroHelper($extract(group, 4, *))
        set tString = $replace(tString, group, macroVal)
    }
    return tString
}

/// Helper metohd to evaluate macro at runtime.
ClassMethod EvaluateMacroHelper(pMacro As %String) As %String [ Internal, Private ]
{
    set stream = ##class(%Stream.TmpCharacter).%New()
    do stream.WriteLine("Class %IPM.Generated.MacroEval")
    do stream.WriteLine("{")
    do stream.WriteLine("ClassMethod EvalMacro() [ CodeMode = objectgenerator ]")
    do stream.WriteLine("{")
    do stream.WriteLine("  Do %code.WriteLine(""#IfDef "_ pMacro _""")")
    do stream.WriteLine("  Do %code.WriteLine("" Quit $$$"_pMacro_""")")
    do stream.WriteLine("  Do %code.WriteLine(""#Else "")")
    do stream.WriteLine("  Do %code.WriteLine("" Quit """""""" "")")
    do stream.WriteLine("  Do %code.WriteLine(""#EndIf "")")
    do stream.WriteLine("  Quit $$$OK")
    do stream.WriteLine("}")
    do stream.WriteLine("}")

    // If it reaches here, pMacro is a valid expression (although may be undefined).
    // We should throw an error instead of failing silently.
    $$$RedirectOutputToLog(1,set sc = $system.OBJ.LoadStream(stream, "ck-d"))
    $$$ThrowOnError(sc)
    set value = $classmethod("%IPM.Generated.MacroEval", "EvalMacro")
    $$$RedirectOutputToLog(1,do $system.OBJ.Delete("%IPM.Generated.MacroEval", "-d"))
    return value
}

/// Wrapper around Config.Namespaces:Get()
ClassMethod GetDatabaseInfoForNamespace(
	pNamespace As %String,
	Output pProperties) [ Internal ]
{
    kill pProperties
    new $namespace
    set $namespace = "%SYS"
    set sc = $classmethod("Config.Namespaces", "Get", pNamespace, .pProperties)
}

ClassMethod GetDatabaseRole()
{
    do ##class(%SYS.Namespace).GetNSInfo($namespace, .nsInfo)
    return $get(nsInfo("Resource"), "%DB_DEFAULT")
}

ClassMethod %RegExReplace(
	pString As %String,
	pName As %String,
	pValue As %String) As %String [ Internal ]
{
    set tString = pString
    set tRegEx = "(?i)\{\$" _ pName _ "\}"
    set tString =  ##class(%Regex.Matcher).%New(tRegEx, tString).ReplaceAll($replace(pValue,"\","\\"))
    set tRegEx = "(?i)\$\{" _ pName _ "\}"
    set tString =  ##class(%Regex.Matcher).%New(tRegEx, tString).ReplaceAll($replace(pValue,"\","\\"))
    quit tString
}

ClassMethod GetDeployedProjectPath(root As %String) As %String
{
    set deployedDirectory = ##class(%File).NormalizeDirectory($$$DeployedXMLDir, root)
    quit deployedDirectory_$$$DeployedXMLName
}

/// Returns whether documents of this type install from the deployed project. Other types are packaged
/// and installed as source, even when their resource sets Deploy="true".
/// <example>
/// write ##class(%IPM.Utils.Module).IsDeployableType("cls") // 1
/// write ##class(%IPM.Utils.Module).IsDeployableType("INC") // 0
/// </example>
ClassMethod IsDeployableType(type As %String) As %Boolean [ CodeMode = expression ]
{
''$listfind($listbuild("CLS", "MAC", "INT"), $zconvert(type, "U"))
}

ClassMethod GetDeployedProjectName(moduleName As %String) As %String [ CodeMode = expression ]
{
moduleName_$$$DeployedProjectSuffix
}

}
