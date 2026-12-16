Include (%occErrors, %syGluedef, %IPM.Common)

Class %IPM.Lifecycle.Base Extends %RegisteredObject [ Abstract, DependsOn = %IPM.DataType.PhaseName ]
{

Property Module As %IPM.Storage.Module [ Private ];

Property PhaseList As %List;

/// $ListBuild list of phases in this lifecycle. <br />
/// For each phase name, an instance method named "%<phase name>" must be defined in the class with a return type of %Status.
Parameter PHASES = {$listfromstring($extract(##class(%IPM.DataType.PhaseName).#VALUELIST,2,*))};

Property Payload As %Stream.Object [ Private ];

Property Installer As %Stream.TmpCharacter [ Private ];

Parameter EXPORTDEPENDENCIES As BOOLEAN = 0;

Parameter DEPLOYBYDEFAULT As BOOLEAN = 0;

Parameter PACKAGING [ Abstract ];

Property HasDeployedResources As %Boolean [ InitialExpression = 0 ];

Method %OnNew(pModule As %IPM.Storage.Module) As %Status [ Private, ServerOnly = 1 ]
{
    set ..Module = pModule
    quit $$$OK
}

Method OnBeforePhase(
	pPhase As %String,
	ByRef pParams) As %Status
{
    quit $$$OK
}

Method OnAfterPhase(
	pPhase As %String,
	ByRef pParams) As %Status
{
    quit $$$OK
}

/// This method can be overrided to include any action that needs to be executed
/// before the process of module's lifecycle, and also before notifying resource processors
Method OnBeforeResourceProcessing(
	pPhase As %String,
	ByRef pParams) As %Status
{
    quit $$$OK
}

/// This method can be overrided to include any action that needs to be executed
/// after the process of module's lifecycle, and also after notifying resource processors
Method OnAfterResourceProcessing(
	pPhase As %String,
	ByRef pParams) As %Status
{
    quit $$$OK
}

Method %DispatchMethod(
	pMethod As %String,
	ByRef pParams,
	pIsComplete As %Boolean = 1,
	Args...) [ ServerOnly = 1 ]
{
    // Match method name with CamelCased lifecycle method
    set convertedMethod = ..MatchSinglePhase(pMethod)

    if $listfind(..#PHASES,convertedMethod)=0 {
        do $zutil(96,3,$$$ERNOMETHOD,1,"","method "_convertedMethod_" of class "_$classname())
    }
    quit ..Module.ExecutePhases(..Module.Name,$listbuild(convertedMethod),pIsComplete,.pParams)
}

/// Merges default parameters into pParams
/// For now, just looks at ^SYS("PackageManager","DefaultParameters")
ClassMethod GetDefaultParameters(
	ByRef pParams,
	pPhases As %List)
{
    merge pParams = ^SYS("PackageManager","DefaultParameters")
}

/// Returns the default resource processor class to use for a given resource name.
ClassMethod GetDefaultResourceProcessor(pResourceName As %String) As %Dictionary.Classname
{
    if ($extract(pResourceName) = "/") {
        if pResourceName [ "/internal/testing/" {
            quit $$$DefaultProcessorPackageDot_"Test"
        }
        quit ""
    }
    set tExtension = $$$ucase($piece(pResourceName,".",*))
    set tShortName = $case(tExtension,
        "PKG":"Package",
        "CLS":"Class",
        "INC":"Include",
        "MAC":"Routine",
        "LOC":"LocalizedMessages",
        "GBL":"Global",
        "DFI":"DeepSeeItem",
        "LUT":"Interoperability",
        "X12":"Interoperability",
        "ESD":"Interoperability",
        "HL7":"Interoperability",
        "DTL":"Class",
        "BPL":"Class",
             :"Document")
    if (tShortName = "") {
        quit ""
    }
    quit $$$DefaultProcessorPackageDot_"Default."_tShortName
}

ClassMethod GetDefaultResourceProcessorProc(
	pLifecycleClass As %Dictionary.Classname,
	pResourceName As %String) As %String [ SqlName = GET_DEFAULT_RESOURCE_PROCESSOR, SqlProc ]
{
    // Fail gracefully (just say there is no default) if pLifecycleClass is empty/invalid.
    set tLifecycleClass = pLifecycleClass
    if (tLifecycleClass = "") {
        quit ""
    }
    if '$$$comClassDefined(tLifecycleClass) {
        // Try default package.
        set tLifecycleClass = $$$DefaultLifecyclePackageDot_tLifecycleClass
    }
    if '$$$comClassDefined(tLifecycleClass) {
        quit ""
    }
    quit $classmethod(tLifecycleClass,"GetDefaultResourceProcessor",pResourceName)
}

/// This method defines what a complete phase means for a given list of phases
ClassMethod GetCompletePhases(pPhases As %List) As %List
{
    // If there is only phase, and the phase is not found in standard phases, it is a custom phase. Return as-is.
    if ($listlength(pPhases) = 1) && ('$listfind(..#PHASES, ..MatchSinglePhase($list(pPhases,1)))) {
        return pPhases
    }
    for i=1:1:$listlength(pPhases) {
        set tPhasesList = ..GetCompletePhasesForOne($list(pPhases,i))
        for j=1:1:$listlength(tPhasesList) {
            set one = $list(tPhasesList,j)
            if one'="" {
                set tPhasesArray(one) = ""
            }
        }
    }
    set tResultingPhases = ""
    for i=1:1:$listlength(..#PHASES) {
        set one = $list(..#PHASES,i)
        if $data(tPhasesArray(one)) {
            set tResultingPhases = tResultingPhases_$listbuild(one)
        }
    }
    quit tResultingPhases
}

/// This method defines what a complete phase means for a given phase
ClassMethod GetCompletePhasesForOne(pOnePhase As %String) As %List
{
    set pOnePhase = $zconvert(pOnePhase, "L")
    quit $case(pOnePhase,
        "clean":            $listbuild("Clean"),
        "initialize":       $listbuild("Initialize"),
        "reload":           $listbuild("Initialize","Reload","*"),
        "validate":         $listbuild("Initialize","Reload","*","Validate"),
        "exportdata":       $listbuild("ExportData"),
        "compile":          $listbuild("Initialize","Reload","*","Validate","Compile"),
        "activate":         $listbuild("Initialize","Reload","*","Validate","Compile","Activate"),
        "document":         $listbuild("Document"),
        "makedeployed":     $listbuild("MakeDeployed"),
        "test":             $listbuild("Initialize","Reload","*","Validate","Compile","Activate","Test"),
        "package":          $listbuild("Initialize","Reload","*","Validate","Compile","Activate","Package"),
        "verify":           $listbuild("Initialize","Reload","*","Validate","Compile","Activate","Package","Verify"),
        "register":         $listbuild("Initialize","Reload","*","Validate","Compile","Activate","Package","Register"),
        "publish":          $listbuild("Initialize","Reload","*","Validate","Compile","Activate","Publish"),
        "applyupdatesteps": $listbuild("Initialize","Reload","*","Validate","Compile","Activate","ApplyUpdateSteps"),
        "configure":        $listbuild("Configure"),
        "unconfigure":      $listbuild("Unconfigure"),
        "sync":             $listbuild("Sync"),
        :                   ""
    )
}

/// Match single inputted phase to the correctly CamelCased lifecycle phase <br/>
ClassMethod MatchSinglePhase(pOnePhase As %String) As %String
{
    set phase = $zconvert(pOnePhase, "L")
    quit $case(phase,
        "clean":            "Clean",
        "initialize":       "Initialize",
        "reload":           "Reload",
        "validate":         "Validate",
        "exportdata":       "ExportData",
        "compile":          "Compile",
        "activate":         "Activate",
        "document":         "Document",
        "makedeployed":     "MakeDeployed",
        "test":             "Test",
        "package":          "Package",
        "verify":           "Verify",
        "register":         "Register",
        "publish":          "Publish",
        "configure":        "Configure",
        "unconfigure":      "Unconfigure",
        "applyupdatesteps": "ApplyUpdateSteps",
        "sync":             "Sync",
        :                   pOnePhase // return the phase as-is if it's a custom phase name
    )
}

Method OnBeforeArtifact(
	pExportDirectory As %String,
	pWorkingDirectory As %String,
	ByRef pParams) As %Status
{
    set tSC = $$$OK
    try {
        // Notify resource processors
        set orderedResourceList = ..Module.GetOrderedResourceList()
        set tKey = ""
        for {
            #dim tResource As %IPM.Storage.ResourceReference
            set tResource = orderedResourceList.GetNext(.tKey)
            quit:(tKey="")

            if $isobject(tResource.Processor) {
                set tSC = $method(tResource.Processor,"OnBeforeArtifact",pExportDirectory,pWorkingDirectory,.pParams)
                if $$$ISERR(tSC) {
                    quit
                }
            }
        }
        if $$$ISERR(tSC) {
            quit
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

Method Log(
	pMessage As %String = "",
	pValues...)
{
    if pMessage'="" {
        write !,"[", $namespace, "|", ..Module.Name, "]", $char(9), $$FormatText^%occMessages(pMessage, pValues...)
    }
}

Method CheckBeforeClean(
	ByRef pParams,
	Output pSkip As %Boolean = 0) As %Status
{
    set tSC = $$$OK
    try {
        set tVerbose = $get(pParams("Verbose"))
        set tLevel = $get(pParams("Clean","Level"),0)
        set tRecurse = $get(pParams("Clean","Recurse"),1)
        set tForce = $get(pParams("Clean","Force"),0)

        if (..Module.GlobalScope && '$get(pParams("Clean","GlobalScope"))) {
            do ..Log("Clean SKIPPED - module has global scope.")
            set pSkip = 1
            quit
        }

        if 'tForce {
            // Check to see if anything depends on this module and return an error status if it does.
            set tSC = ##class(%IPM.Utils.Module).GetDependentsList(.tList,,..Module.Name)
            if $$$ISERR(tSC) {
                quit
            }

            set tModList = ""
            for i=1:1:tList.Count() {
                set tName = tList.GetAt(i).Name
                if '$data(pParams("Clean","Cycle",tName)) {
                    set tModList = tModList_$listbuild(tName)
                }
            }

            if ($listlength(tModList) > 0) && (tLevel > 0) {
                do ..Log("Clean SKIPPED - required by " _ $listlength(tModList) _ " other module" _ $case($listlength(tModList),1:"",:"s") _ ". (" _ $listtostring(tModList,"; ") _ ")")
                set pSkip = 1
                quit
            }
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    if pSkip {
        set pParams("Clean","Skip",..Module.Name) = ""
    }
    quit tSC
}

Method %Clean(ByRef pParams) As %Status
{
    set tSC = $$$OK
    try {
        set pParams("Clean","Cycle",..Module.Name) = ""

        set tVerbose = $get(pParams("Verbose"))
        set tLevel = $get(pParams("Clean","Level"),0)
        set tRecurse = $get(pParams("Clean","Recurse"),1)

        // Create an instance of the repository manager singleton
        // This makes it available at lower stack levels, which helps
        // to avoid significant duplicate work in dependency resolution.
        set tRepositoryManager = ##class(%IPM.Repo.Manager).%Get(.tSC)
        $$$ThrowOnError(tSC)

        set tSC = ..CheckBeforeClean(.pParams,.tSkip)
        $$$ThrowOnError(tSC)
        if (tSkip) {
            quit
        }

        if (tLevel > 0) {
            set deleteSC = ..DeleteResourceDocuments(.pParams)
            if $$$ISERR(deleteSC) {
                do $system.Status.DecomposeStatus(deleteSC, .errors)
                for i = 1:1:errors {
                    write !,"WARNING: ",errors(i)
                }
            }
        }

        if tRecurse {
            for i=1:1:..Module.Dependencies.Count() {
                set tModName = ..Module.Dependencies.GetAt(i).Name
                if $data(pParams("Clean","Cycle",tModName)) {
                    continue
                }
                zkill pParams("Clean","Skip",tModName)
                if ##class(%IPM.Storage.Module).NameExists(tModName) {
                    // Log uninstalls of dependents
                    set log = ##class(%IPM.General.HistoryTemp).UninstallInit(tModName)
                    do log.InitPhase("Clean")
                    set tModObj = ##class(%IPM.Storage.Module).NameOpen(tModName,,.tModSC)
                    if $$$ISERR(tModSC) {
                        write !,"WARNING: "_$system.Status.GetErrorText(tModSC)
                        do log.FinalizePhase("Clean", tModSC)
                        set status = log.Finalize(tModSC)
                        if '$$$ISOK(status) {
                            set tSC = $system.Status.AppendStatus(tSC, status)
                        }
                        continue
                    }
                    set tSC = log.SetVersion(tModObj.Version)
                    if $$$ISERR(tSC) {
                        quit
                    }

                    kill tParams
                    merge tParams = pParams
                    zkill:'tRecurse tParams("Clean","Force")
                    set tParams("Clean","Level") = tLevel + 1
                    set tParams("Clean","Nested") = 1
                    set tSC = tModObj.Lifecycle.Clean(.tParams)
                    if $$$ISERR(tSC) {
                        do log.FinalizePhase("Clean", tSC)
                        set status = log.Finalize(tSC)
                        if $$$ISERR(status) {
                            set tSC = $system.Status.AppendStatus(tSC, status)
                        }
                        quit
                    }
                    if '$data(tParams("Clean","Skip",tModName)) {
                        set tSC = ##class(%IPM.Storage.Module).NameDelete(tModName)
                        if $$$ISERR(tSC) {
                            do log.FinalizePhase("Clean", tSC)
                            set status = log.Finalize(tSC)
                            if $$$ISERR(status) {
                                set tSC = $system.Status.AppendStatus(tSC, status)
                            }
                            quit
                        }
                        write:tVerbose !,"Deleted ",tModName
                    }
                    do log.FinalizePhase("Clean", $$$OK)
                    set tSC = log.Finalize($$$OK)
                }
            }
            if $$$ISERR(tSC) {
                quit
            }
        }

        if (tLevel > 0) && '$get(pParams("Clean","Nested"),0) {
            // Check if StudioDocument.Module class still exists before trying to delete
            if $$$comClassDefined("%IPM.StudioDocument.Module") {
                set tSC = ##class(%IPM.StudioDocument.Module).Delete(..Module.Name_".ZPM")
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

/// Deletes the documents the module's resources resolve to, after running each processor's Clean, which may
/// handle the resource itself. With testCodeOnly, deletes only the documents of resources <method>IsTestCode</method>
/// accepts, and runs no processor's Clean.
/// Returns the errors of the documents it could not delete, rather than stopping at the first.
Method DeleteResourceDocuments(
	ByRef params,
	testCodeOnly As %Boolean = 0) As %Status
{
    set verbose = $get(params("Verbose"))
    set removeMapped = $get(params("Clean","GlobalScope"),0)
    set sc = $$$OK
    set orderedResourceList = ..Module.GetOrderedResourceList()
    set key = ""
    for {
        #dim resource As %IPM.Storage.ResourceReference
        set resource = orderedResourceList.GetNext(.key)
        quit:key=""

        if testCodeOnly {
            continue:'..IsTestCode(resource)
        } elseif $isobject(resource.Processor) && resource.IsActive("Clean") {
            $$$ThrowOnError(resource.Processor.OnPhase("Clean",.params,.resourceHandled))
            if resourceHandled {
                continue
            }
        }

        kill children
        do resource.ResolveChildren(.children)
        set childKey = ""
        for {
            set childKey = $order(children(childKey))
            quit:childKey=""

            if ($extract(childKey) = "/") {
                continue
            }

            set name = $piece(childKey,".",1,*-1)
            set extension = $zconvert($piece(childKey,".",*),"U")
            continue:extension=""
            continue:name=""
            set deleteArray(extension,name) = ""
        }
    }

    // Pass 1: non-projection classes
    // Pass 2: projection classes (extending %Projection.AbstractProjection)
    // This gives RemoveProjection a decent chance of working if other classes in the module define projections of that type.
    for pass = 1,2 {
        if $data(deleteArray("CLS")) {
            kill classArray,deferArray
            merge classArray = deleteArray("CLS")
            set className = ""
            for {
                set className = $order(classArray(className))
                quit:className=""

                if 'removeMapped && ##class(%Library.RoutineMgr).IsMapped(className_".CLS") {
                    write !,"WARNING: Skipping mapped resource ",className,".CLS"
                    continue
                }

                set compiled = $$$comClassDefined(className)
                if compiled || $$$defClassDefined(className) {
                    // Test for (primary super) [ "~%Projection.AbstractProjection~" rather than $classmethod/%Extends to avoid <CLASS DOES NOT EXIST>
                    if (pass = 1) && compiled && ($$$comClassKeyGet(className,$$$cCLASSprimarysuper) [ "~%Projection.AbstractProjection~") {
                        set deferArray(className) = ""
                        continue
                    }
                    set sc = $$$ADDSC(sc, $system.OBJ.Delete(className,$select(verbose:"d",1:"-d")))
                }
            }
            kill deleteArray("CLS")
            merge deleteArray("CLS") = deferArray
        }
    }

    kill deleteArray("PKG") // Handled above due to ResolveChildren

    // Clean up other items individually.
    set type = ""
    for {
        set type = $order(deleteArray(type))
        quit:type=""

        set item = ""
        for {
            set item = $order(deleteArray(type,item))
            quit:item=""

            set fullName = item_"."_type

            if 'removeMapped && ##class(%Library.RoutineMgr).IsMapped(fullName) {
                write !,"WARNING: Skipping mapped resource ",fullName
                continue
            }

            if verbose {
                write !,"Deleting ",fullName
            }
            set sc = $$$ADDSC(sc, ##class(%Library.RoutineMgr).Delete(fullName))
        }
    }
    return sc
}

/// Returns 1 if resource is code that test or verify loads into the namespace: a <UnitTest>, or a document
/// resource with Scope="test" or Scope="verify".
ClassMethod IsTestCode(resource As %IPM.Storage.ResourceReference) As %Boolean
{
    set processor = resource.Processor
    if '$isobject(processor) {
        return 0
    }
    if processor.%IsA("%IPM.ResourceProcessor.Test") {
        return 1
    }
    return resource.IsTestScoped() && processor.%IsA("%IPM.ResourceProcessor.Default.Document")
}

Method %ExportData(ByRef pParams) As %Status
{
    quit $$$OK
}

Method %Configure(ByRef pParams) As %Status
{
    set tSC = $$$OK
    try {

        if (..Module.InstallerClass '= "") {
            set tVerbose = $get(pParams("Verbose"),0)
            // getting custom parameters from command line or <Default> element
            do ##class(%IPM.Storage.ModuleSetting.Default).GetCustomParameters(.customParams,..Module, .pParams)
            set tDeveloperMode = ..Module.IsDev()
            set tDatabaseName = $get(pParams("Configure","DatabaseName"))
            set tIsUpgrade = $get(pParams("Configure","IsUpgrade"),0)
            merge tVars = pParams
            merge tVars = pParams("Configure","Parameters")
            kill tVars("Configure","Parameters")
            set tVars("PackageManager","Lifecycle") = $this
            set tVars("InstallDir") = ..Module.Root

            // Call OnInstallComponent
            set tSC = $classmethod(..Module.InstallerClass,"OnInstallComponent",tDatabaseName,tVerbose,tDeveloperMode,tIsUpgrade)
            if $$$ISERR(tSC) {
                quit
            }

            // Call OnConfigureComponent
            set tSC = $classmethod(..Module.InstallerClass,"OnConfigureComponent",$namespace,tVerbose,.tVars)
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

Method %Unconfigure(ByRef pParams) As %Status
{
    set tSC = $$$OK
    try {
        if (..Module.InstallerClass '= "") {
            set tVerbose = $get(pParams("Verbose"),0)
            set tDeveloperMode = ..Module.IsDev()
            set tDatabaseName = $get(pParams("Configure","DatabaseName"))
            set tIsUpgrade = $get(pParams("Configure","IsUpgrade"),0)
            set tPurge = $get(pParams("Configure","Purge"),0)
            merge tVars = pParams
            merge tVars = pParams("Configure","Parameters")
            kill tVars("Configure","Parameters")
            set tVars("PackageManager","Lifecycle") = $this

            // Call OnUnconfigureComponent
            set tSC = $classmethod(..Module.InstallerClass,"OnUnconfigureComponent",$namespace,tVerbose,tPurge,.tVars)
            if $$$ISERR(tSC) {
                quit
            }

            // Call OnUnInstallComponent
            set tSC = $classmethod(..Module.InstallerClass,"OnUnInstallComponent",tDatabaseName,tVerbose)
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

/// Incrementally sync changed files from disk into the namespace for a dev-mode module.
/// Thin lifecycle hook: ExecutePhases dispatches phases via $method on the lifecycle instance,
/// so this must be an instance method here. The sync orchestration itself lives in
/// %IPM.General.Sync.Pipeline.
Method %Sync(ByRef params) As %Status
{
    return ##class(%IPM.General.Sync.Pipeline).Run(..Module, .params)
}

Method %Initialize(ByRef pParams) As %Status
{
    set status = $$$OK
    try {
        set orderedResourceList = ..Module.GetOrderedResourceList()
        set key = ""
        for {
            set resource = orderedResourceList.GetNext(.key)
            quit:key=""
            if $isobject(resource.Processor) && resource.IsActive("Initialize") {
                set status = $$$ADDSC(status,resource.Processor.OnPhase("Initialize",.pParams))
            }
        }

        set preloadRoot = $get(pParams("RootDirectory"))_"preload"
        set verbose = $get(pParams("Verbose"))
        if ##class(%File).DirectoryExists(preloadRoot) {
            set tSC = $system.OBJ.ImportDir(preloadRoot, "*", $select(verbose:"d",1:"-d")_$select($tlevel:"/multicompile=0", 1: ""), .errorLog, 1, .tImported)
            set tSC = ##class(%IPM.Utils.Module).RemoveUnsupportedFileErrors(tSC, .errorLog)
            if $$$ISERR(tSC) { quit }
            set tSC = ##class(%IPM.Utils.LegacyCompat).UpdateSuperclassAndCompile(.tImported)
            if $$$ISERR(tSC) { quit }
        } elseif verbose {
            write !,"Skipping preload - directory does not exist."
        }
    } catch ex {
        set status = ex.AsStatus()
    }
    quit status
}

/// Adds each of module's <Mapping> elements to the current namespace.
ClassMethod ApplyModuleMappings(
	module As %IPM.Storage.Module,
	verbose As %Boolean = 0)
{
    set key = ""
    for {
        #dim mapping As %IPM.Storage.MappingReference
        set mapping = module.Mappings.GetNext(.key)
        quit:key=""

        set name = $piece(mapping.Name,".",1,*-1)
        set extension = $piece(mapping.Name,".",*)
        set source = mapping.SourceResolved

        set sc = $case(extension,
            "GBL":##class(%IPM.Utils.Module).AddGlobalMapping($namespace,name,source),
            "INC":##class(%IPM.Utils.Module).AddRoutineMapping($namespace,name,,source),
            "MAC":##class(%IPM.Utils.Module).AddRoutineMapping($namespace,name,"MAC",source),
            "PKG":##class(%IPM.Utils.Module).AddPackageMapping($namespace,name,source),
            "":##class(%IPM.Utils.Module).AddRoutineMapping($namespace,name,"ALL",source))
        $$$ThrowOnError(sc)
        if verbose {
            write !, "Added "_extension_" mapping "_name_" from database "_source
        }
    }
}

Method %Reload(ByRef pParams) As %Status
{
    set tSC = $$$OK
    try {
        // If %SourceControl has been set up by the caller (e.g., ^build), ensure that it does not interfere with resource reload.
        // (Sometimes %Studio.SourceControl.ISC will complain about files not being checked out.)
        new %SourceControl

        set tModuleName = ..Module.Name
        set devMode = ..Module.IsDev()
        set tVerbose = $get(pParams("Verbose"))
        set tRoot = $get(pParams("RootDirectory"))
        if (tRoot = "") && devMode {
            set tRoot = ..Module.Root
        }
        do ..LoadEnvironmentConfig($get(pParams("EnvFiles")))

        // For now, no-op if no root is configured.
        quit:tRoot=""

        set tRoot = ##class(%File).NormalizeDirectory("",tRoot)
        set tSC = $system.OBJ.Load(tRoot_"module.xml","/nodisplay",.error,.tLoadedList) quit:$$$ISERR(tSC)

        // Validate loaded module
        set first = $$$lcase($order(tLoadedList("")))
        if (first = "") {
            set tSC = $$$ERROR($$$GeneralError,"No module definition found.")
            quit
        }
        if ($order(tLoadedList("")) '= $order(tLoadedList(""),-1)) {
            set tSC = $$$ERROR($$$GeneralError,"module.xml is malformed; it may only contain one document.")
            quit
        }
        if ($piece($$$ucase(first),".",*) '= "ZPM") {
            set tSC = $$$ERROR($$$GeneralError,"No module definition found.")
            quit
        }
        if (tModuleName '= $piece(first,".",1,*-1)) {
            set tSC = $$$ERROR($$$GeneralError,"Module name mismatch.") quit
        }

        #; Reopen, useful in Packaging deployed modules
        set ..Module = ##class(%IPM.Storage.Module).NameOpen(tModuleName,,.tSC)
        $$$ThrowOnError(tSC)

        do ..ApplyModuleMappings(..Module, tVerbose)

        $$$ThrowOnError(..InstallOrDownloadPythonRequirements(tRoot, .pParams))

        // Reload the module definition
        set tSC = ..Module.%Reload()
        if $$$ISERR(tSC) {
            quit
        }

        if (..Module.Root '= tRoot) {
            if tVerbose {
                write !,"Changing module root from '"_..Module.Root_"' to '"_tRoot_"'"
            }
            set tSC = ##class(%IPM.ExtensionBase.SourceControl.Interface).%OnChangeModuleRoot(..Module)
            $$$ThrowOnError(tSC)
        }

        set ..Module.Root = tRoot
        $$$ThrowOnError(..Module.%Save())

        set tGlobalScope = ..Module.GlobalScope && '$get(pParams("Reload","ForceLocalScope"),0)
        set tAbsolutePrefix = $char($parameter("%IPM.ExtensionBase.SourceControl.Interface","NOPREFIXCHARCODE"))

        // Ensures, for example, that HS.PM isn't mapped to ^Sources("MODULE","HS.PM")_"HS/module.xml"
        if devMode {
            set ^Sources = $get(^Sources)
            set ^Sources("MODULE","*","NoFolders")=1
            set ^Sources("MODULE",..Module.Name) = tAbsolutePrefix_tRoot
        }

        // Resource processing
        set orderedResourceList = ..Module.GetOrderedResourceList()
        // Mappings must exist before any load, because loading deployed code writes every deployed resource at once
        if ##class(%IPM.General.Mode).ShouldMap(..Module, .pParams) {
            set tKey = ""
            for {
                set tResource = orderedResourceList.GetNext(.tKey)
                quit:tKey=""
                if $isobject(tResource.Processor) && tResource.IsActive("Reload") {
                    $$$ThrowOnError(tResource.Processor.OnConfigureMappings(.pParams))
                }
            }
        }
        set tSC = $$$OK
        set tKey = ""
        for {
            set tResource = orderedResourceList.GetNext(.tKey)
            quit:tKey=""
            if $isobject(tResource.Processor) && tResource.IsActive("Reload") {
                set tSC = $$$ADDSC(tSC,tResource.Processor.OnPhase("Reload",.pParams))
            }
        }
        if $$$ISERR(tSC) {
            quit
        }

        // call %OnModifyResources to let the source control class do any other mapping it needs to
        set tSC = ##class(%IPM.ExtensionBase.SourceControl.Interface).%OnModifyResources(..Module)
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

Method InstallOrDownloadPythonRequirements(
	pRoot As %String = "",
	ByRef pParams,
	download As %Boolean = 0)
{
    set cmd = $get(pParams("cmd"))
    if ('download && '$listfind($listbuild("install", "load", "update"), cmd)) {
        quit $$$OK
    }
    set tVerbose = $get(pParams("Verbose"))
    if $get(pParams("BypassPyDeps"), 0) {
        if tVerbose {
        write !, "Skipping installation of Python dependencies because -bypass-py-deps is set."
        }
        quit $$$OK
    }
    set tExtraPipFlags = $zstrip($get(pParams("ExtraPipFlags"), ""), "<>WC")
    set pythonRequirements = ##class(%File).NormalizeFilename("requirements.txt", pRoot)
    if '##class(%File).Exists(pythonRequirements) {
        quit $$$OK
    }
    set tSC = $$$OK
    try {
        set target = ##class(%File).NormalizeDirectory("python", $system.Util.ManagerDirectory())
        if '$system.CLS.IsMthd("%SYS.Python", "Import") {
            throw ##class(%Exception.General).%New("Embedded Python is not available in this instance.")
        }
        set processType = ""
        set tSysModule = ##class(%SYS.Python).Import("sys")
        set tPyMajor = tSysModule."version_info".major
        set tPyMinor = tSysModule."version_info".minor
        set tPyMicro = tSysModule."version_info".micro
        set tPyVersion = tPyMajor_"."_tPyMinor_"."_tPyMicro
        if download {
            set processType = "Download Python wheels"
            do ..Log(processType _ " START")
            write:tVerbose !
            set wheelsPath = ##class(%File).NormalizeFilename("wheels", pRoot)
            set command = ..ResolvePipCaller(.pParams) _ $listbuild("download", "-r", "requirements.txt", "-d", wheelsPath, "--python-version", tPyVersion, "--only-binary=:all:") _ $listfromstring(tExtraPipFlags, " ")
            if tVerbose {
                write !, "Running "
                zwrite command
            } else {
                set stdout = ""
            }
            set sc = ##class(%IPM.Utils.Module).RunCommand(pRoot, command, .stdout)
            $$$ThrowOnError(sc)
        } else {
            set processType = "requirements.txt"
            do ..Log(processType _ " START")
            write:tVerbose !
            set pipArgs = $listbuild("install", "-r", "requirements.txt", "--python-version", tPyVersion, "--only-binary=:all:") _ $listfromstring(tExtraPipFlags, " ")
            set tSC = ##class(%IPM.Utils.Module).PipInstall(pipArgs, target, 'tVerbose, tVerbose, pRoot, .pParams)
            $$$ThrowOnError(tSC)
        }
        do ..Log(processType _ " SUCCESS")
    } catch ex {
        set tSC = ex.AsStatus()
        do ..Log(processType _ " FAILURE")
    }
    quit tSC
}

ClassMethod ResolvePipCaller(ByRef pParams) As %List
{
    set tUseStandalonePip = ##class(%IPM.Repo.UniversalSettings).GetValue("UseStandalonePip")
    set tPipCaller = ##class(%IPM.Repo.UniversalSettings).GetValue("PipCaller")

    if tPipCaller '= "" {
        if tUseStandalonePip = 1 {
            return $listbuild(tPipCaller)
        } elseif tUseStandalonePip = 0 {
            return $listbuild(tPipCaller, "-m", "pip")
        } else {
            set msg = "Detected PipCaller=""" _ tPipCaller _ """ but UseStandalonePip is not properly set." _ $char(13, 10)
            set msg = msg _ "Please set UseStandalonePip to 1 (if using a pip executable) or 0 (if using a python executable)." _ $char(13, 10)
            set msg = msg _ "Example: zpm ""config set UseStandalonePip 1"""
            throw ##class(%Exception.General).%New(msg)
        }
    }
    return ..DetectPipCaller(tUseStandalonePip, $get(pParams("Verbose"), 0))
}

/// Auto-detects a pip caller when PipCaller is not configured. Tries, in order:
/// flexible Python (PythonRuntimeLibrary), irispip.exe (Windows),
/// python3/python in PATH, pip3/pip in PATH. Throws if nothing is found.
ClassMethod DetectPipCaller(
	pUseStandalonePip As %Boolean,
	pVerbose As %Boolean = 0) As %List
{
    if pVerbose {
        write !,"Detecting pip caller"
    }

    // First try to detect flexible python (in 2024.2 and later)
    set result = ..DetectFlexiblePythonCaller(pUseStandalonePip, pVerbose)
    if result '= "" {
        return result
    }

    // For windows, try to find irispip.exe (in 2024.1 and earlier)
    if $$$isWINDOWS {
        if pVerbose {
            write !, "Attempting to find irispip.exe..."
        }
        set irispip = ##class(%File).NormalizeFilename("irispip.exe", $system.Util.BinaryDirectory())
        if ##class(%File).Exists(irispip) {
            if pVerbose {
                write "Success!"
            }
            return $listbuild(irispip)
        }
        if pVerbose {
            write "Not Found"
        }
    }

    // UseStandalonePip is a tristate: 0 = python only, 1 = pip only, "" = try both.
    // The '=1 / '=0 checks implement that: when unset, both blocks run.

    // Unless UseStandalonePip is set to 1, try to find python3 or python
    if pUseStandalonePip '= 1 {
        if pVerbose {
            write !, "Attempting to find python3 or python..."
        }
        for cmd = "python3", "python" {
            if $$$isWINDOWS {
                set cmd = cmd _ ".exe"
            }
            set cmd = $listbuild(cmd, "-m", "pip")
            set cwd = ##class(%SYSTEM.Util).InstallDirectory()
            set tSC = ##class(%IPM.Utils.Module).RunCommand(cwd, cmd, "")
            if $$$ISOK(tSC) {
                if pVerbose {
                    write "Success!"
                }
                return cmd
            }
            if pVerbose {
                write "Not Found"
            }
        }
    }

    // Unless UseStandalonePip is set to 0, try to find pip3 or pip
    if pUseStandalonePip '= 0 {
        if pVerbose {
            write !, "Attempting to find pip3 or pip..."
        }
        for cmd = "pip3", "pip" {
            if $$$isWINDOWS {
                set cmd = cmd _ ".exe"
            }
            set cmd = $listbuild(cmd)
            set cwd = ##class(%SYSTEM.Util).InstallDirectory()
            set tSC = ##class(%IPM.Utils.Module).RunCommand(cwd, cmd, "")
            if $$$ISOK(tSC) {
                if pVerbose {
                    write "Success!"
                }
                return cmd
            }
            if pVerbose {
                write "Not Found"
            }
        }
    }

    throw ##class(%Exception.General).%New("Could not find a suitable pip caller. Run: zpm ""config set PipCaller <path>"" and zpm ""config set UseStandalonePip 0"" (python executable) or 1 (pip executable)")
}

/// Looks for executables by searching names in priority order across all dirs.
/// Returns the full path of the highest-priority name found, or "" if none exists.
ClassMethod FindExecutableInDirs(dirs As %List, names As %List) As %String
{
    set namePtr = 0
    while $listnext(names, namePtr, name) {
        set dirPtr = 0
        while $listnext(dirs, dirPtr, dir) {
            set path = dir _ name
            if $$$isWINDOWS {
                set path = path _ ".exe"
            }
            if ##class(%File).Exists(path) {
                return path
            }
        }
    }
    return ""
}

/// Attempts to find a pip caller using PythonRuntimeLibrary from iris.cpf (IRIS 2024.2+).
/// Returns a $list command suitable for RunCommand, or "" if unavailable or not found.
ClassMethod DetectFlexiblePythonCaller(useStandalonePip As %Boolean, verbose As %Boolean = 0) As %List
{
    if '$system.CLS.IsMthd("%SYS.Python", "GetPythonInfo") {
        return ""
    }

    if verbose {
        write !, "Attempting to find flexible python... "
    }

    do ##class(%SYS.Python).GetPythonInfo(.info)
    if '$data(info("CPF_PythonRuntimeLibrary"), pyDylib) || (pyDylib = "") {
        return ""
    }

    set dylibDir = ##class(%File).GetDirectory(pyDylib, 1)
    set versionedName = ..VersionedPythonName(pyDylib)

    // Search the .so directory, the sibling bin/, and all PATH directories.
    // The sibling bin/ covers distros where the runtime lib and executables are
    // co-located under lib/ (e.g. RHEL: /usr/lib64/libpython3.12.so + /usr/lib64/python3.12).
    // PATH covers distros with a multiarch layout where the .so and executables
    // are not co-located (e.g. Ubuntu: /usr/lib/x86_64-linux-gnu/libpython3.12.so.1.0
    // but /usr/bin/python3.12).
    set searchDirs = $listbuild(dylibDir, ##class(%File).NormalizeDirectory(##class(%File).NormalizeFilename("../bin", dylibDir)))
    set envPath = $system.Util.GetEnviron("PATH")
    for i=1:1:$length(envPath, ":") {
        set dir = $piece(envPath, ":", i)
        if dir '= "" {
            set searchDirs = searchDirs _ $listbuild(##class(%File).NormalizeDirectory(dir))
        }
    }

    if useStandalonePip '= 1 {
        set pythonNames = $listbuild("python3", "python")
        if versionedName '= "" {
            set pythonNames = $listbuild(versionedName) _ pythonNames
        }
        set interpreter = ..FindExecutableInDirs(searchDirs, pythonNames)
        if interpreter '= "" {
            if verbose {
                write "Success!"
            }
            return $listbuild(interpreter, "-m", "pip")
        }
        if verbose {
            write !, "Python interpreter not found in flexible Python directories"
        }
    }

    if useStandalonePip '= 0 {
        set pipNames = $listbuild("pip3", "pip")
        if versionedName '= "" {
            set pipNames = $listbuild("pip" _ $piece(versionedName, "python", 2)) _ pipNames
        }
        set pipExec = ..FindExecutableInDirs(searchDirs, pipNames)
        if pipExec '= "" {
            if verbose {
                write "Success!"
            }
            return $listbuild(pipExec)
        }
        if verbose {
            write !, "pip not found in flexible Python directories"
        }
    }

    return ""
}

/// Given a path to a Python runtime shared library, returns the versioned executable
/// name (e.g. "python3.12") derived from the filename, or "" if one cannot be determined.
/// Only handles the Linux .so convention (libpythonX.Y.so[.1.0]); other platforms
/// (macOS .dylib, Windows .dll) return "" and fall through to unversioned PATH search.
ClassMethod VersionedPythonName(dylib As %String) As %String
{
    // Strip the directory to work with just the filename
    set filename = ##class(%File).GetFilename(dylib)

    // libpythonX.Y.so[.anything] -> "libpythonX.Y"
    set base = $piece(filename, ".so")
    if base = filename {
        // No ".so" in the name — not a Linux shared library we can parse
        return ""
    }

    // "libpythonX.Y" -> "pythonX.Y"
    if $extract(base, 1, 3) '= "lib" {
        return ""
    }
    set name = $extract(base, 4, *)

    // Require the result to look like pythonX.Y (major.minor, both numeric)
    if '$match(name, "^python[0-9]+\.[0-9]+$") {
        return ""
    }
    return name
}

Method %Validate(ByRef pParams) As %Status
{
    // NOTE: Resource processor classes and their attributes are validated in OnBeforePhase,
    // so Validate isn't totally pointless.
    quit $$$OK
}

Method %Compile(ByRef pParams) As %Status
{
    set tSC = $$$OK
    try {
        set tVerbose = $get(pParams("Verbose"))
        set devMode = ..Module.IsDev()
        // A build compiles Deploy="true" classes and routines even when the module is marked deployed,
        // except items this install's Reload took from a deployed project, because such items have no source to compile.
        set isKitBuild = ..Module.IsBuild()
        set fromDeployedProject = $data($$$DeployedProjectInstalled(##class(%IPM.Utils.Module).GetDeployedProjectPath(..Module.Root)))

        // Setting $$$BuildFlag (a % variable) turns on storage checking, which will be handled/implemented by %SourceControl
        // if SourceControlCreate() defines it. (See OnAfterStorage method, which the composite extension passes along
        // to the primary source control class.)
        new $$$BuildFlag
        set $$$BuildFlag = 1
        if devMode {
            // We only want to do this for the scope of the module in dev mode, so both variables are New'd here.
            new %SourceControl
            $$$ThrowOnError(##class(%Studio.SourceControl.Interface).SourceControlCreate())
        }

        // Compile items within the module that are compilable using OnPhase
        set orderedResourceList = ..Module.GetOrderedResourceList()
        set tKey = ""
        for {
            #dim tResource As %IPM.Storage.ResourceReference
            set tResource = orderedResourceList.GetNext(.tKey)
            quit:tKey=""

            // Nothing compiles a resource inactive in the module's mode, so a CompileAfter on it is already satisfied
            if 'tResource.IsInMode() {
                set tHandledMap(tResource.Name) = ""
                continue
            }
            set tHandled = 0
            if $isobject(tResource.Processor) && tResource.IsActive("Compile") {
                do tResource.Processor.OnPhase("Compile",.pParams,.tHandled)
                if (tHandled) {
                    set tHandledMap(tResource.Name) = ""
                    continue
                }
            }
        }

        // Build maps of other compilable things
        set tKey = ""
        for {
            set tResource = orderedResourceList.GetNext(.tKey)
            quit:tKey=""

            if '$data(tHandledMap(tResource.Name)) && $isobject(tResource.Processor) && tResource.IsActive("Compile") {
                if tResource.Processor.%IsA("%IPM.ResourceProcessor.AbstractCompilable") && tResource.Processor.CompileFromProject {
                    if tVerbose {
                        write !, tResource.Name_" was loaded as deployed code, so compilation isn't needed."
                    }
                    set tNothingToCompile(tResource.Name) = ""
                } elseif tResource.Processor.%IsA("%IPM.ResourceProcessor.AbstractCompilable") {
                    kill tOneResourceList
                    set tOneResourceList(tResource.Name) = ""
                    set tSC = tResource.ResolveChildren(.tOneResourceList)
                    $$$ThrowOnError(tSC)

                    set tCompilableMap(tResource.Name) = ""

                    // Prerequisites
                    // Builds two maps:
                    // tDependencyMap("<thing to compile first>","<thing dependent on it>") = ""
                    // tDependentMap("<dependent thing>","<thing to compile first>") = ""
                    set tCompileAfterList = $listfromstring(tResource.Processor.CompileAfter)
                    if (tCompileAfterList '= "") {
                        set tPointer = 0
                        while $listnext(tCompileAfterList,tPointer,tDependency) {
                            if '$data(tHandledMap(tDependency)) {
                                set tDependencyMap(tDependency,tResource.Name) = ""
                                set tDependentMap(tResource.Name,tDependency) = ""
                            }
                        }
                    }

                    // Compile Flags (second grouping)
                    set tFlags = tResource.Processor.Flags
                    set tFlags = $case(tFlags,"":"<none>",:tFlags)

                    // Just copy the first level of subscripts (resource names), not all the gory details.
                    set tOneResourceKey = ""
                    set tAnyToCompile = 0
                    for {
                        set tOneResourceKey = $order(tOneResourceList(tOneResourceKey))
                        quit:(tOneResourceKey="")
                        set tDeployed = $get(tOneResourceList(tOneResourceKey, "Deploy")) && ##class(%IPM.Utils.Module).IsDeployableType($piece(tOneResourceKey, ".", *))
                        if 'devMode && tDeployed && ..Module.Deployed && ('isKitBuild || fromDeployedProject) {
                            continue
                        }
                        if ##class(%IPM.Utils.Module).IsDeployed(tOneResourceKey) {
                            set tDeployedSkipped(tResource.Name) = ""
                            continue
                        }
                        set tCompileFlagMap(tFlags,tResource.Name,tOneResourceKey) = ""
                        set tAnyToCompile = 1
                    }

                    // Everything under this resource is already deployed, so no compile pass will
                    // ever claim it. Leaving it in tCompilableMap would stall the loop below, which
                    // only clears resources it compiles.
                    if 'tAnyToCompile {
                        kill tCompilableMap(tResource.Name)
                        set tNothingToCompile(tResource.Name) = ""
                    }
                }
            }
        }

        set tKey = ""
        for {
            set tKey = $order(tDeployedSkipped(tKey))
            quit:tKey=""
            if $data(tNothingToCompile(tKey)) {
                write !, tKey, " is deployed in this namespace, so Compile skips it."
            }
        }

        // Resources with nothing to compile are treated as already compiled for dependency purposes.
        set tKey = ""
        for {
            set tKey = $order(tNothingToCompile(tKey))
            quit:tKey=""

            kill tDependencyMap(tKey)
            set tDependent = ""
            for {
                set tDependent = $order(tDependentMap(tDependent))
                quit:tDependent=""

                kill tDependentMap(tDependent, tKey)
            }
        }

        // Ensure there are no CompileAfter dependencies on resources absent from the module.
        set tKey = ""
        for {
            set tKey = $order(tDependencyMap(tKey))
            quit:tKey=""

            if '$data(tCompilableMap(tKey)) {
                set tCulprit = $order(tDependencyMap(tKey,""))
                set tSC = $$$ERROR($$$GeneralError,$$$FormatText("Resource '%1' cannot compile after nonexistent/non-compilable resource '%2'",tCulprit,tKey))
                $$$ThrowStatus(tSC)
            }
        }
        // Compile in multiple passes, grouped by compile flags.
        set tCompiledSomething = 0
        for {
            if '$data(tCompilableMap) {
                quit
            }

            set tCompiledSomething = 0
            set tFlags = ""
            for {
                set tFlags = $order(tCompileFlagMap(tFlags))
                quit:tFlags=""

                // Build array of classes to compile with a given set of compile flags
                kill tFlagSet
                merge tFlagSet = tCompileFlagMap(tFlags)
                set tResourceKey = ""
                kill tCompileArray
                set tCompileList = ""
                for {
                    set tResourceKey = $order(tFlagSet(tResourceKey))
                    quit:tResourceKey=""

                    if '$data(tDependentMap(tResourceKey)) {
                        merge tCompileArray = tFlagSet(tResourceKey)
                        set tCompileList = tCompileList_$listbuild(tResourceKey)
                        kill tCompileFlagMap(tFlags,tResourceKey)
                        kill tCompilableMap(tResourceKey)
                    }
                }

                set tNoCompileLock = '$get(pParams("NoLock"))
                // Actually do the compile
                if $data(tCompileArray)>1 {
                    set tCompiledSomething = 1
                    set tStruct = $select(tVerbose:"d",1:"-d")_$select(tNoCompileLock:"-l",1:"")_tFlags
                    set tSC = ##class(%IPM.Utils.LegacyCompat).UpdateSuperclassAndCompile(.tCompileArray, .tStruct)
                    $$$ThrowOnError(tSC)
                }

                // Update dependency tracking to reflect that things were compiled.
                // Reminder:
                // tDependencyMap("<thing to compile first>","<thing dependent on it>") = ""
                // tDependentMap("<dependent thing>","<thing to compile first>") = ""
                set tPointer = 0
                while $listnext(tCompileList,tPointer,tCompiledResource) {
                    set tDependent = ""
                    for {
                        set tDependent = $order(tDependencyMap(tCompiledResource,tDependent))
                        quit:tDependent=""

                        kill tDependentMap(tDependent,tCompiledResource)
                    }
                    kill tDependencyMap(tCompiledResource)
                }
            }

            // Cycle detection. Anything not compilable has already been removed above, so a
            // resource still waiting its turn here is waiting on itself.
            if 'tCompiledSomething {
                set tFailedResources = ""
                set tResource = ""
                for {
                    set tResource = $order(tCompilableMap(tResource))
                    quit:tResource=""
                    set tFailedResources = tFailedResources_$listbuild(tResource)
                }
                set tSC = $$$ERROR($$$GeneralError,$$$FormatText("Failed to resolve compile order of module resources: %1",$listtostring(tFailedResources,", ")))
                $$$ThrowStatus(tSC)
            }
        }

        // Stamp file baselines for sync change detection (dev mode only).
        // Non-fatal: stamping failure must not break a normal compile cycle.
        // Done after compile so a failed compile keeps the previous hashes, and the next sync retries the changed files.
        if devMode && '$get(pParams("SkipSync"), 0) {
            try {
                $$$ThrowOnError(##class(%IPM.Storage.FileHash).StampModule(..Module))
            } catch stampEx {
                write !, "WARNING: sync baseline stamping failed: ", $system.Status.GetOneErrorText(stampEx.AsStatus())
            }
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

Method %Activate(ByRef pParams) As %Status
{
    quit $$$OK
}

Method %Test(ByRef pParams) As %Status
{
    set tSC = $$$OK
    try {
        // Load dependencies scoped to the "Test" phase that are not yet installed.
        do ##class(%IPM.Utils.Module).LoadDependencies(..Module, ..PhaseList, .pParams)

        set orderedResourceList = ..Module.GetOrderedResourceList()
        set tKey = ""
        for {
            set tResource = orderedResourceList.GetNext(.tKey)
            quit:tKey=""
            if $isobject(tResource.Processor) && tResource.IsActive("Test") {
                set tSC = $$$ADDSC(tSC,tResource.Processor.OnPhase("Test",.pParams))
            }
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

/// Note: This is a utility method, and not a full lifecycle phase at this point.
/// This method exports the module's resources, based on the mappings defined in ^Sources (by %Reload), to the specified directory.
/// If no directory is provided, a new temp directory is created (returned by reference).
/// If dependencies are to be exported, <var>pDependencyGraph</var> is augmented with a "Location" subscript
/// with the relative path within <var>pTargetDirectory</var> in which the module's contents have been exported.
Method %Export(
	ByRef pParams,
	ByRef pTargetDirectory As %String,
	Output pDependencyGraph) As %Status
{
    set tSC = $$$OK
    try {
        set tVerbose = $get(pParams("Verbose"))
        merge tParams = pParams
        set ..HasDeployedResources = 0

        kill pDependencyGraph
        if ($get(pTargetDirectory) = "") {
            set pTargetDirectory = $$$lcase(..Module.Name_"-"_..Module.VersionString)
            set pTargetDirectory = ##class(%File).NormalizeDirectory(pTargetDirectory, ##class(%IPM.Utils.File).CreateTempDirectory(##class(%SYS.System).TempDirectory()))
        }

        if '##class(%File).DirectoryExists(pTargetDirectory) {
            set tSC = ##class(%IPM.Utils.File).CreateDirectoryChain(pTargetDirectory)
            if $$$ISERR(tSC) {
                quit
            }
        }

        set tExportDependencies = $get(pParams("ExportDependencies"), ..#EXPORTDEPENDENCIES)
        // Scoped resources ship only with -include-tests, even when the running command is test or verify.
        set phaseList = ""
        set ptr = 0
        while $listnext(..PhaseList, ptr, onePhase) {
            if '$listfind($listbuild("test", "verify"), $$$lcase(onePhase)) {
                set phaseList = phaseList _ $listbuild(onePhase)
            }
        }
        if $get(pParams("IncludeTests"), ..Module.IncludeTests) {
            set phaseList = phaseList _ $listbuild("Test", "Verify")
        }
        set tSC = ..Module.GetResolvedReferences(.tResourceArray, tExportDependencies, phaseList, .pDependencyGraph)
        if $$$ISERR(tSC) {
            quit
        }

        // First pass: if we're exporting dependencies, build an array of modules from which we are deriving things.
        if tExportDependencies {
            set tModuleName = ""
            for {
                set tModuleName = $order(tResourceArray(tModuleName))
                quit:(tModuleName="")
                if tModuleName '= ..Module.Name {
                    do ..CheckDependencyExportable(tModuleName, ..GetInstalledMode(tModuleName))
                }
                set tFullResourceName = ""
                for {
                    set tFullResourceName = $order(tResourceArray(tModuleName, tFullResourceName))
                    quit:(tFullResourceName="")

                    set tExt = $piece(tFullResourceName,".",*)
                    set tName = $piece(tFullResourceName,".",1,*-1)
                    if ($$$ucase(tExt) = "ZPM") {
                        if (tName '= ..Module.Name) {
                            set pDependencyGraph(tName,"Location") = ".modules/m"_$increment(dependencyCount)_"/"
                        }
                    }
                }
            }
        }

        set tModuleName = ""
        set exportPythonDependencies = $get(pParams("ExportPythonDependencies"), 0)
        for {
            set tModuleName = $order(tResourceArray(tModuleName))
            if (tModuleName = "") {
                quit
            }
            if exportPythonDependencies {
                set tModule = ##class(%IPM.Storage.Module).NameOpen(tModuleName)
                do ..ExportPythonDependencies(tModule, .pParams)
                // Recalculate resource array to pick up any python dependencies added during export
                $$$ThrowOnError(..Module.GetResolvedReferences(.tResourceArray,tExportDependencies,phaseList,.pDependencyGraph))
            }
            kill tSingleModuleArray
            merge tSingleModuleArray = tResourceArray(tModuleName)

            // A module marked deployed exports its Deploy="true" items as a studio project. An unmarked
            // one exports them as source, with no project, because install loads every Deploy="true"
            // item from the project whenever one ships.
            if tModuleName = ..Module.Name {
                set isDeployed = ..Module.Deployed
            } else {
                set dependency = ##class(%IPM.Storage.Module).NameOpen(tModuleName, , .sc)
                $$$ThrowOnError(sc)
                set isDeployed = dependency.Deployed
            }
            kill tParams($$$DeployedProjectIndex)
            set tDeployedProject = ""
            if isDeployed {
                set tDeployedProjectName = ##class(%IPM.Utils.Module).GetDeployedProjectName(tModuleName)
                set tDeployedProject = ##class(%Studio.Project).%OpenId(tDeployedProjectName)
                if '$isobject(tDeployedProject) {
                    set tDeployedProject = ##class(%Studio.Project).%New()
                    set tDeployedProject.Name = tDeployedProjectName
                }
                do tDeployedProject.Items.Clear()
                set tParams($$$DeployedProjectIndex) = tDeployedProject
            }

            do ..ExportSingleModule(.tSingleModuleArray, pTargetDirectory, .pDependencyGraph, .tParams, tVerbose, ..GetInstalledMode(tModuleName))

            if $isobject(tDeployedProject) {
                // Validate the deployed project once, now that all its items have been added
                // (%IPM.ResourceProcessor.Default.Document skips the per-item check for this reason).
                $$$ThrowOnError(tDeployedProject.Check())

                // Export the deployed project for this module to the target directory, if it's non-empty
                if tDeployedProject.Items.Count() > 0 {
                    // Intentionally not calling .%Save() on the project; we don't want to persist it.
                    set tDeployTargetDirectory = pTargetDirectory _ $get(pDependencyGraph(tModuleName, "Location"))
                    set tDeployedProjectPath = ##class(%IPM.Utils.Module).GetDeployedProjectPath(tDeployTargetDirectory)
                    $$$ThrowOnError(tDeployedProject.DeployToFile(tDeployedProjectPath, $select(tVerbose:"d",1:"-d")_"/createdirs"))
                    set ..HasDeployedResources = 1
                    // Deployed code runs only on the platform version that compiled it
                    do ##class(%IPM.Utils.Manifest).PinFile(##class(%File).NormalizeFilename("module.xml", tDeployTargetDirectory))
                    set pinnedModules(tModuleName) = ""
                }
            }
        }
        // An artifact with any deployed code is deployed, so its root manifest is pinned even when
        // only a dependency ships a Deployed.xml
        if ..HasDeployedResources && '$data(pinnedModules(..Module.Name)) {
            do ##class(%IPM.Utils.Manifest).PinFile(##class(%File).NormalizeFilename("module.xml", pTargetDirectory))
        }

        /// Always keep these files
        set staticFiles = $listbuild(
            "readme.md",
            "changelog.md",
            "license",
            "requirements.txt",
        )
        set tRes = ##class(%File).FileSetFunc(..Module.Root)
        while tRes.%Next() {
            continue:tRes.Type'="F"
            continue:'$listfind(staticFiles,$$$LOWER(tRes.ItemName))
            set tSourcePath = tRes.Name
            set tExportPath = ##class(%File).NormalizeFilename(tRes.ItemName, pTargetDirectory)
            set tGood = ##class(%File).CopyFile(tSourcePath, tExportPath,1,.tReturn)
            if 'tGood {
                set tSC = $$$ERROR($$$GeneralError,$$$FormatText("Error copying file '%1' to '%2': %3",tSourcePath,tExportPath,tReturn))
                quit
            }
            write:tVerbose !,tSourcePath," -> ",tExportPath
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

/// Downloads Python wheels for Python dependencies into the /root/wheels directory of the module. Also updates module.xml with the Python Wheel resources.
Method ExportPythonDependencies(
	module As %IPM.Storage.Module,
	ByRef pParams)
{
    set orderedResourceList = module.GetOrderedResourceList()
    set key = ""
    set resourceNameList = ""
    for {
        set resource = orderedResourceList.GetNext(.key)
        quit:key=""
        set resourceNameList = resourceNameList_$listbuild($zconvert(resource.Name, "l"))
    }

    set root = ##class(%File).NormalizeDirectory("", module.Root)
    $$$ThrowOnError(..InstallOrDownloadPythonRequirements(root, .pParams, 1))
    set wheelsDir = ##class(%File).NormalizeDirectory("wheels", module.Root)
    if '##class(%File).DirectoryExists(wheelsDir) {
        // A module without Python requirements legitimately has no wheels directory, so this is only worth warning about
        // when requirements.txt exists but the download produced nothing.
        if ##class(%File).Exists(##class(%File).NormalizeFilename("requirements.txt", root)) {
            write !, "WARNING: No wheels directory for this module: "_wheelsDir_" not found"
        }
        quit
    }
    set stmt = ##class(%SQL.Statement).%New()
    $$$ThrowOnError(stmt.%PrepareClassQuery("%File", "FileSet"))
    set rset = stmt.%Execute(wheelsDir, "*.whl")
    $$$ThrowSQLIfError(rset.%SQLCODE,rset.%Message)
    while rset.%Next(.sc) {
        set wheelFileName = rset.%Get("ItemName")
        set type = rset.%Get("Type")
        if (type '= "F") || (wheelFileName = "") {
            continue
        }
        if '$listfind(resourceNameList, $zconvert(wheelFileName, "l")) {
            do ##class(%IPM.StudioDocument.Module).AddPythonWheels(module.Name, wheelFileName)
        }
    }
    $$$ThrowOnError(sc)
}

/// Throws if the module is installed in prod mode.
/// A prod install lacks its dev and build items, so its artifact would too.
Method CheckPackageable()
{
    if ..Module.IsProd() {
        set message = ..Module.Name _ " is installed in prod mode, so it cannot be packaged. Load or install it again with -build -force to switch to build mode and keep what prod mode installed, or uninstall " _ ..Module.Name _ " first for a clean build."
        $$$ThrowStatus($$$ERROR($$$GeneralError, message))
    }
}

/// Throws if dependency moduleName, installed in mode, cannot be exported with its parent.
Method CheckDependencyExportable(
	moduleName As %String,
	mode As %IPM.DataType.Mode)
{
    if mode = "prod" {
        set message = "Dependency " _ moduleName _ " is installed in prod mode, so it cannot be exported. Load or install it again with -build -force to switch to build mode, or package without -export-deps."
        $$$ThrowStatus($$$ERROR($$$GeneralError, message))
    }
}

/// Returns the mode moduleName is installed in.
Method GetInstalledMode(moduleName As %String) As %IPM.DataType.Mode
{
    if moduleName = ..Module.Name {
        return ..Module.Mode
    }
    set module = ##class(%IPM.Storage.Module).NameOpen(moduleName, , .sc)
    $$$ThrowOnError(sc)
    return module.Mode
}

/// In build mode, removes the test code <method>IsTestCode</method> accepts and the dependencies
/// <method>GetScopedDependenciesToRemove</method> finds, so the package is the same as if test and verify had not run.
/// With IncludeTests the dependencies stay, because <method>LoadTestResources</method> would install them again.
Method UnloadTestResources(ByRef params)
{
    if '..Module.IsBuild() {
        quit
    }
    set sc = ..DeleteResourceDocuments(.params, 1)
    if $$$ISERR(sc) {
        set error = $$$ERROR($$$GeneralError, "Could not remove the test code of " _ ..Module.Name _ " before packaging it")
        $$$ThrowStatus($$$EMBEDSC(error, sc))
    }
    if $get(params("IncludeTests"), ..Module.IncludeTests) {
        quit
    }

    merge uninstallParams("Verbose") = params("Verbose")
    set names = ..GetScopedDependenciesToRemove()
    set ptr = 0
    while $listnext(names, ptr, name) {
        // Forced, because only other candidates depend on a candidate and they are uninstalled first
        set sc = ##class(%IPM.Storage.Module).Uninstall(name, 1, 0, .uninstallParams)
        if $$$ISERR(sc) || ##class(%IPM.Storage.Module).NameExists(name) {
            set error = $$$ERROR($$$GeneralError, "Could not uninstall " _ name _ ", a test-scoped dependency of " _ ..Module.Name _ ", before packaging it")
            $$$ThrowStatus($$$EMBEDSC(error, sc))
        }
    }
}

/// Returns the installed modules that only the module's Scope="test" and Scope="verify" dependencies need, dependents
/// first. A module stays if an unscoped reference chain from the module or another installed module reaches it.
/// A module with GlobalScope also stays, because uninstall skips it and its code is mapped from elsewhere.
/// Reads only installed modules' stored dependencies, so it never contacts a repository.
Method GetScopedDependenciesToRemove() As %List
{
    set key = ""
    for {
        set reference = ..Module.Dependencies.GetNext(.key)
        quit:key=""
        set names = ##class(%IPM.Storage.Module).GetKnownDependencies(reference.Name, 1)
        set ptr = 0
        while $listnext(names, ptr, name) {
            if reference.Scope = "" {
                set needed(name) = ""
            } else {
                set candidates(name) = ""
            }
        }
    }
    if '$data(candidates) {
        return ""
    }

    set result = ##class(%SQL.Statement).%ExecDirect(, "select Name, GlobalScope from %IPM_Storage.ModuleItem where Name != ?", ..Module.Name)
    $$$ThrowSQLIfError(result.%SQLCODE, result.%Message)
    while result.%Next(.sc) {
        $$$ThrowOnError(sc)
        set name = result.%Get("Name")
        if '$data(candidates(name)) || result.%Get("GlobalScope") {
            set names = ##class(%IPM.Storage.Module).GetKnownDependencies(name, 1)
            set ptr = 0
            while $listnext(names, ptr, dependencyName) {
                set needed(dependencyName) = ""
            }
        }
    }
    $$$ThrowOnError(sc)

    // GetDependencyNames() lists dependencies first and leaves out modules that are not installed
    set ordered = ""
    set names = ..Module.GetDependencyNames()
    set ptr = 0
    while $listnext(names, ptr, name) {
        if $data(candidates(name)) && '$data(needed(name)) && (name '= $$$IPMModuleName) {
            set ordered = $listbuild(name) _ ordered
        }
    }
    return ordered
}

/// Installs the module's test- and verify-scoped dependencies, then loads and compiles its Scope="test" and
/// Scope="verify" code resources from the module root. They are out of scope in every phase of a package run,
/// so each processor runs with its own scope as the phase.
/// With loadUnitTests, then loads and compiles the <UnitTest> resources, which may build on the scoped classes.
Method LoadTestResources(
	ByRef params,
	loadUnitTests As %Boolean)
{
    if ..Module.Root = "" {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "-include-tests needs the module's source, but '" _ ..Module.Name _ "' has no root directory registered. Load it from source in this namespace first, or package without -include-tests."))
    }
    if '##class(%Library.File).DirectoryExists(..Module.Root) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "-include-tests needs the module's source, but the root directory of '" _ ..Module.Name _ "' is not readable: " _ ..Module.Root))
    }

    // package-database forces its lifecycle on the root module only
    merge dependencyParams = params
    kill dependencyParams("Lifecycle")
    do ##class(%IPM.Utils.Module).LoadDependencies(..Module, ..PhaseList _ $listbuild("Test", "Verify"), .dependencyParams)

    set verbose = $get(params("Verbose"))
    // The export reads the namespace, so mappings are unneeded, and a database package must not add
    // Config.MapPackages entries to the namespace it copies.
    merge loadParams = params
    set loadParams("NoMapping") = 1

    kill unitTests
    set orderedResourceList = ..Module.GetOrderedResourceList()
    set key = ""
    for {
        #dim resource As %IPM.Storage.ResourceReference
        set resource = orderedResourceList.GetNext(.key)
        quit:key=""
        continue:'..IsTestCode(resource)||'resource.IsInMode()

        if resource.Processor.%IsA("%IPM.ResourceProcessor.Test") {
            set unitTests($increment(unitTests)) = resource.Processor
            continue
        }
        write:verbose !, "  Loading test resource ", resource.Name
        do resource.Processor.SetParams(.loadParams)
        $$$ThrowOnError(resource.Processor.OnPhase(resource.Scope, .loadParams))

        kill children
        $$$ThrowOnError(resource.ResolveChildren(.children))
        set docName = ""
        for {
            set docName = $order(children(docName))
            quit:docName=""
            // Filter on the extension rather than on whether the document exists, so a test document that
            // failed to load fails the compile.
            continue:'..IsCodeResourceName(docName)
            set toCompile(docName) = ""
        }
    }

    if $data(toCompile) {
        // CompileList rather than Compile, because the item names carry their extension (Foo.Bar.CLS).
        write:verbose !, "  Compiling test documents..."
        $$$ThrowOnError($system.OBJ.CompileList(.toCompile, "ck-d"))
    }

    quit:'loadUnitTests
    for i = 1:1:$get(unitTests) {
        write:verbose !, "  Loading unit tests ", unitTests(i).ResourceReference.Name
        do unitTests(i).LoadTests(verbose)
    }
}

/// Whether a resource or document name is one of the types that compiles into the routines database.
ClassMethod IsCodeResourceName(name As %String) As %Boolean
{
    quit $listfind($listbuild("CLS", "PKG", "MAC", "INT", "INC"), $zconvert($piece(name, ".", *), "U")) > 0
}

Method %Package(ByRef pParams) As %Status [ Abstract ]
{
    set tSC = $$$OK
    try {
        // TODO: Implement
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

Method %Verify(ByRef pParams) As %Status
{
    set tSC = $$$OK
    try {
        new $namespace
        set tInitNS = $select($namespace="%SYS": "USER", 1: $namespace)
        set tVerbose = $get(pParams("Verbose"))
        set explicitQuiet = ($data(pParams("Verbose")) && (pParams("Verbose") = 0))

        // Suppress module install/load noise in quiet mode; ended before resource processors
        // run so each processor can manage its own output (Test.cls still shows summary + failures).
        // Null device is process-scoped, so suppression survives the namespace switch below.
        if explicitQuiet {
            set suppressor = ##class(%IPM.Utils.OutputSuppressor).%New()
        }

        if '$get(pParams("Verify","InCurrentNamespace"),0) {
            set tMustCreate = 1
            set tMustLoad = 1
            set tNewNamespace = tInitNS _ "-VERIFY"
            set pParams("verifyNamespace") = tNewNamespace
            if $get(pParams("Verify", "PreDeleteNamespace")) {
                do ##class(%IPM.Utils.Build).DeleteNamespace(tNewNamespace)
            }

            if $get(pParams("Verify","Reuse"),0) || $get(pParams("Verify","SkipLoad"),0) {
                set tModuleExists = ##class(%IPM.Utils.Module).NamespaceHasModule(tNewNamespace,..Module.Name)
                if (tModuleExists) {
                    // Permit the VERIFY namespace to be reused.
                    set tMustCreate = 0
                    if $get(pParams("Verify","SkipLoad"),0) {
                        // Also, do not bother updating the module installed in the VERIFY namespace.
                        set tMustLoad = 0
                    }
                }
            }

            if tMustCreate {
                // Create a new namespace and load the module in it.
                #dim tNSConfig As %IPM.Storage.ModuleSetting.NamespaceConfig
                set tNSConfig = ..Module.GetNamespaceConfig()
                set tSysReqs = ..Module.SystemRequirements
                if $isobject(tSysReqs) && (tSysReqs.Interoperability = "enabled") {
                    set tNSConfig.EnableEnsemble = 1
                }

                // Create namespace in which to run tests and switch to it.
                $$$ThrowOnError(##class(%IPM.Utils.Build).InitializeNamespace("VERIFY",tVerbose,.tNewNamespace,tNSConfig))

                // Map ^UnitTest* from its home in the original namespace to the VERIFY namespace.
                $$$ThrowOnError(##class(%IPM.Utils.Build).MapGlobalEquivalently("UnitTest*",tInitNS,tNewNamespace))

                // Map the package manager itself equivalently in the VERIFY namespace.
                $$$ThrowOnError(##class(%IPM.Utils.Build).MapRoutineEquivalently("%IPM.*",tInitNS,,tNewNamespace))
                $$$ThrowOnError(##class(%IPM.Utils.Build).MapPackageEquivalently("%IPM",tInitNS,tNewNamespace))

                // Map globals for %IPM.Repo.Definition and %IPM.Repo.Filesystem.Cache
                // from the original namespace to the VERIFY namespace
                for tClass = "%IPM.Repo.Definition","%IPM.Repo.Filesystem.Cache" {
                    $$$ThrowOnError(##class(%IPM.Utils.Build).MapClassDataEquivalently(tClass,tInitNS,tNewNamespace))
                }

                // Install this module artifact in the VERIFY namespace.
                write:tVerbose !,"Installing ",..Module.Name," ",..Module.VersionString," in namespace ",tNewNamespace
                merge tParams = pParams
                set tParams("Reload","ForceLocalScope") = 1
                set tParams("NoJournal") = 1 // Disable journaling (and therefore also transactions); the VERIFY namespace is a throwaway.
                // If we will enable Ensemble or HealthShare, default to single-threaded module load to avoid issues with mapping changes in parallel load.
                if tNSConfig.EnableEnsemble || tNSConfig.EnableHealthShare {
                    set tParams("Threads") = 1
                } else {
                    merge tParams("Threads") = pParams("Verify","Threads")
                }
            }

            // Use prod mode so prod configuration such as CPF merges runs on the build instance
            set tParams("Mode") = "prod"
            set $namespace = tNewNamespace

            if (tMustLoad) {
                set tSC = ..OnBeforeVerifyLoad(.tParams)
                $$$ThrowOnError(tSC)
                if (..Payload.Size > 0) {
                    // If we have a payload from the package phase, always use it.
                    $$$ThrowOnError(..OnInstallFromPayload(.tParams))
                } else {
                    // Otherwise, try to install from the module root.
                    set tRoot = $get(pParams("Verify","SourceDirectory"),..Module.Root)
                    if (tRoot = "") {
                        set tSC = $$$ERROR($$$GeneralError,$$$FormatText("No module root defined for module '%1'",..Module.Name))
                        $$$ThrowStatus(tSC)
                    }
                    $$$ThrowOnError(##class(%IPM.Utils.Module).LoadModuleFromDirectory(tRoot,.tParams))
                }
            }
        }

        // The Verify phase works on the module installed in this namespace, so its resources load there.
        // Its root stays the original module's, set only in memory.
        set verifyModule = ..Module
        if ($namespace '= tInitNS) && ##class(%IPM.Storage.Module).NameExists(..Module.Name) {
            set verifyModule = ##class(%IPM.Storage.Module).NameOpen(..Module.Name, , .tSC)
            $$$ThrowOnError(tSC)
            set verifyModule.Root = ..Module.Root
            set verifyModule.Lifecycle.PhaseList = ..PhaseList
        }

        // Load dependencies scoped to the "Verify" phase that are not yet installed.
        do ##class(%IPM.Utils.Module).LoadDependencies(verifyModule, ..PhaseList, .pParams, "prod")

        // End suppression before resource processors run — each handles its own output.
        set suppressor = ""

        set orderedResourceList = verifyModule.GetOrderedResourceList()
        set tKey = ""
        for {
            #dim tResource As %IPM.Storage.ResourceReference
            set tResource = orderedResourceList.GetNext(.tKey)
            quit:tKey=""

            set tHandled = 0
            if $isobject(tResource.Processor) && tResource.IsActive("Verify") {
                set tSC = $$$ADDSC(tSC,tResource.Processor.OnPhase("Verify",.pParams,.tHandled))
            }
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

Method %Publish(ByRef pParams) As %Status
{
    set tSC = $$$OK
    try {
        // Perform the "Package" phase to prepare the module for publishing
        // ..Payload is populated by %Package. So need to make sure it's using the same lifecycle object.
        set pParams("LifecycleObject") = $this
        // The call to `..Package` will be routed to %IPM.Lifecycle.Base:%DispatchMethod() since `Package` is not a known method of this class.
        $$$ThrowOnError(..Package(.pParams, 0))

        set tVerbose = $get(pParams("Verbose"))
        set tRelease = $get(pParams("Release"),$get(pParams("zpm","Release"),0))
        set tPublishTo = $get(pParams("PublishTo"),$get(pParams("zpm","PublishTo"),""))
        set tNewVersion = $get(pParams("NewVersion"),$get(pParams("zpm","NewVersion"),""))
        set tUseExternalName = $get(pParams("UseExternalName"),$get(pParams("zpm","UseExternalName"),0))

        // Determine which server/registry to publish to
        set tServer =  ""
        if tPublishTo '= "" {
            set tServer = ##class(%IPM.Repo.Definition).ServerDefinitionKeyOpen(tPublishTo,,.tSC)
        }

        if '$isobject(tServer) {
            set tRS = ##class(%IPM.Repo.Http.Definition).PublishingServerFunc()
            if (tRS.%SQLCODE = 0) && tRS.%Next() {
                set tServer = $classmethod(tRS.Class,"%OpenId", tRS.ID)
            }
        }

        if $$$ISERR(tSC)||'$isobject(tServer) {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "No server found to publish to."))
        }
        if tVerbose {
            write !,"Publish to: ", tServer.URL
        }
        if tNewVersion '= "" {
            set tNewVersion = ##class(%IPM.General.SemanticVersion).FromString(tNewVersion)
        }

        set tPublishClient = tServer.GetPublishService()
        if '$isobject(tPublishClient) {
            set tSC = $$$ERROR($$$GeneralError,$$$FormatText("Repository '%1' does not support publishing modules.",tServer.Name))
            $$$ThrowStatus(tSC)
        }
        set tModule = ##class(%IPM.Repo.Remote.ModuleInfo).%New()
        set tModule.Name = $select(tUseExternalName: ..Module.ExternalName, 1: ..Module.Name)
        // Apparently, an empty name can pass the %IPM.DataType.ModuleName:IsValid check
        if tModule.Name = "" {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Cannot publish module with empty name."))
        }
        if '##class(%IPM.DataType.ModuleName).IsValid(tModule.Name) {
            $$$ThrowStatus($$$ERROR($$$GeneralError,$$$FormatText("Module name '%1' is invalid for publishing",tModule.Name)))
        }
        if tRelease && ('..Module.IsLocked()) {
            set tSC = ..Module.Lock()
            if $$$ISERR(tSC) {
                quit
            }
        }
        set tSC = ..%Installer(.pParams)
        if $$$ISERR(tSC) {
            quit
        }
        set tModule.VersionString = ..Module.VersionString
        // Publish type comes from the running lifecycle, not the module's Packaging property.
        // ..Module.Packaging records how the module was loaded (may be stale); the PACKAGING
        // parameter is fixed per lifecycle class and reflects how it's being published now.
        if ($parameter($this, "PACKAGING") = "database") {
            set tModule.IPMPackaging = "database"
        } elseif ..HasDeployedResources {
            set tModule.Deployed = 1
            set tModule.PlatformVersion = $$$CurrentPlatformVersion
        }
        set tSC = ..Module.XMLExportToStream(tModule.Manifest)
        if $$$ISERR(tSC) {
            quit
        }
        // Pin the registry manifest the way the export pinned the payload's root module.xml
        if tModule.Deployed {
            set pinned = ##class(%IPM.Utils.Manifest).Transform(tModule.Manifest, $$$CurrentPlatformVersion)
            set manifestBytes = ""
            while 'pinned.AtEnd {
                set manifestBytes = manifestBytes _ pinned.Read()
            }
            set manifestText = $zconvert(manifestBytes, "I", "UTF8")
            // The text is decoded now, so drop the declaration naming its byte encoding
            if $extract(manifestText, 1, 5) = "<?xml" {
                set manifestText = $piece(manifestText, "?>", 2, *)
            }
            $$$ThrowOnError(tModule.Manifest.Clear())
            $$$ThrowOnError(tModule.Manifest.Write(manifestText))
        }
        set tSC = tModule.Payload.CopyFrom(..Payload)
        if $$$ISERR(tSC) {
            quit
        }
        set tSC = tModule.Installer.CopyFrom(..Installer)
        if $$$ISERR(tSC) {
            quit
        }

        $$$ThrowOnError(tPublishClient.PublishModule(tModule))

        // May need to update the version of the currently-installed module.
        if $data(tNewVersion),$isobject(tNewVersion) {
            write:tVerbose !,"Version: ", tNewVersion.ToString()
            set ..Module.Version = tNewVersion
            set tSC = ##class(%IPM.Utils.Module).ExportDocumentForObject(..Module)
            $$$ThrowOnError(tSC)
        }
    } catch e {
        if (e.Name["ZSOAP") {
            set tSC = $get(%objlasterror,e.AsStatus())
        } else {
            set tSC = e.AsStatus()
        }
    }
    quit tSC
}

/// Allows for subclasses to do additional setup or modify pParams before the "verify" phase runs.
Method OnBeforeVerifyLoad(ByRef pParams) As %Status
{
    quit $$$OK
}

Method OnInstallFromPayload(ByRef pParams) As %Status
{
    set tSC = $$$OK
    try {
        set tTmpStream = ##class(%Stream.FileBinary).%New()
        $$$ThrowOnError(tTmpStream.CopyFromAndSave(..Payload))
        $$$ThrowOnError(##class(%IPM.Utils.Module).LoadModuleFromArchive(..Module.Name,..Module.VersionString,tTmpStream,.pParams))
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

Method %Installer(ByRef pParams) As %Status
{
    set tSC = $$$OK
    try {
        if (..Module.Name = $$$IPMModuleName) {
            write !,"Build Installer for ", ..Module.Name
            set tSC = ##class(IPM.Installer).Make(..Payload, ..Installer)
            if $$$ISERR(tSC) {
                quit
            }
        }
    } catch e {
        set tSC = e.AsStatus()
    }

    quit tSC
}

Method %Document(ByRef pParams) As %Status
{
    set tSC = $$$OK
    set tInitTLevel = $tlevel
    try {
        tstart

        // Recurse (unless told otherwise) to ensure documentation for dependencies is up to date.
        set tModuleDependencies = ""
        if $get(pParams("Document","Recurse"),1) {
            // Ensure that we only resolve dependencies once (to avoid duplicate effort)
            set tSC = ..Module.BuildDependencyGraph(.tDependencyGraph)
            $$$ThrowOnError(tSC)

            // tDependencyGraph format: see %IPM.Storage.Module:BuildDependencyGraph for the node
            // layout. Only <depth> and <server> are used here.
            // tDependencyGraph(<module name>,<dependent module name>_" "_<version string>) = <required version expression>
            // <server> being empty means it's already installed.
            // All these modules need to already be installed.

            set tModuleName = ""
            for {
                set tModuleName = $order(tDependencyGraph(tModuleName),1,tModuleInfo)
                if (tModuleName = "") {
                    quit
                }

                set tDepth = $list(tModuleInfo)
                set tServer = $list(tModuleInfo,2)
                if (tServer '= "") {
                    set tErrorMsg = $$$FormatText("Cannot build documentation for module '%1' because required module '%2' is not installed.",..Module.Name,tModuleName)
                    $$$ThrowStatus($$$ERROR($$$GeneralError,tErrorMsg))
                }

                set tDepthArray(tDepth) = $get(tDepthArray(tDepth))_$listbuild(tModuleName)

                set tDependentModule = ""
                for {
                    set tDependentModule = $order(tDependencyGraph(tModuleName,tDependentModule))
                    if (tDependentModule = "") {
                        quit
                    }

                    set tDependentModuleName = $piece(tDependentModule," ") // Split out name from string with <name>_" "_<version>
                    set tModuleDependents(tModuleName) = $get(tModuleDependents(tModuleName))_$listbuild(tDependentModuleName)
                    set tModuleDependencies(tDependentModuleName,tModuleName) = ""
                }
            }

            // At this stage:
            // tModuleDependents(<module name>) has a $ListBuild list of names of module that depend on on <module name> directly
            // tModuleDependencies(<module name>) has subscripts with names of modules on which <module name> depends directly

            set tDepth = ""
            for {
                set tDepth = $order(tDepthArray(tDepth),-1,tModuleList)
                if (tDepth = "") {
                    quit
                }

                // Ensure documentation is generated for dependency
                set tPointer = 0
                while $listnext(tModuleList,tPointer,tModuleName) {
                    // Update modules dependent on tModuleName with their indirect dependencies
                    // Because the outer loop starts with the lowest level of dependencies, this doesn't need to be recursive.
                    set tDependentPointer = 0
                    set tDependentList = $get(tModuleDependents(tModuleName))
                    while $listnext(tDependentList,tDependentPointer,tDependentName) {
                        // Modules dependent on this module also depend on things this module depends on.
                        merge tModuleDependencies(tDependentName) = tModuleDependencies(tModuleName)
                    }

                    // Build a list of all recursive dependencies for this module (just put array subscripts into a $ListBuild list)
                    set tSubDependencies = ""
                    set tSubDependency = ""
                    for {
                        set tSubDependency = $order(tModuleDependencies(tModuleName,tSubDependency))
                        if (tSubDependency = "") {
                            quit
                        }

                        set tSubDependencies = tSubDependencies_$listbuild(tSubDependency)
                    }

                    // Kill tParams just in case a previous call to ExecutePhases modified it.
                    kill tParams
                    merge tParams = pParams
                    set tParams("Document","Recurse") = 0
                    set tParams("Document","Dependencies") = tSubDependencies
                    set tSC = ##class(%IPM.Storage.Module).ExecutePhases(tModuleName,$listbuild("Document"),,.tParams)
                    $$$ThrowOnError(tSC)

                    set tModuleDependencies = tModuleDependencies_$listbuild(tModuleName)
                }
            }
        } else {
            set tModuleDependencies = $get(pParams("Document","Dependencies"))
        }
        tcommit
    } catch e {
        set tSC = e.AsStatus()
    }
    while ($tlevel > tInitTLevel) { trollback 1 }
    quit tSC
}

/// Resolves items makedeployed would deploy. Sets items(moduleName, documentName) = ""
/// for each item (e.g. items("manual-deploy-app","ManualDeployPkg.Item.cls")=""). Applies build-mode and
/// deployability filters.
Method GetItemsToDeploy(
    recurse As %Boolean,
    ByRef params,
    Output items)
{
    kill items

    $$$ThrowOnError(..Module.GetResolvedReferences(.tResourceArray, recurse, $listbuild("MakeDeployed"), .graph))

    set tModuleKey = ""
    for {
        set tModuleKey = $order(tResourceArray(tModuleKey))
        quit:(tModuleKey="")
        // A recursive deploy reaches dependencies, and only those in build mode are deployed
        if ..GetInstalledMode(tModuleKey) '= "build" {
            continue
        }
        set tResourceKey = ""
        for {
            set tResourceKey = $order(tResourceArray(tModuleKey, tResourceKey))
            quit:(tResourceKey="")

            // Skip file resources - these are handled separately;
            // "deployment" is the responsibility of resource processor classes.
            if ($extract(tResourceKey) = "/") {
                continue
            }

            // A child not active in its module's mode was never loaded
            if '##class(%IPM.General.Mode).Includes($get(tResourceArray(tModuleKey, tResourceKey, "Mode")), "build") {
                continue
            }

            kill tResourceInfo
            merge tResourceInfo = tResourceArray(tModuleKey, tResourceKey)
            set tResourceInfo("Name") = tResourceKey
            set tSC = ..OnDetermineResourceDeployability(.params, .tResourceInfo, .tDeploy)
            $$$ThrowOnError(tSC)

            // Where deployment means something for another type, its resource processor
            // handles it in OnBeforePhase/OnAfterPhase.
            set tExt = $$$ucase($piece(tResourceKey, ".", *))
            if tDeploy && ##class(%IPM.Utils.Module).IsDeployableType(tExt) {
                set items(tModuleKey, tResourceKey) = ""
            }
        }
    }
    quit
}

/// Warns in build mode when package would ship source instead of deployed code.
/// Lists the undeployed items and shows the makedeployed command to run.
Method WarnUndeployedItems(
    recurse As %Boolean,
    ByRef params)
{
    if '..Module.IsBuild() {
        quit
    }

    do ..GetItemsToDeploy(recurse, .params, .items)

    set moduleName = ""
    for {
        set moduleName = $order(items(moduleName))
        quit:moduleName=""

        kill undeployedItems
        set item = ""
        for {
            set item = $order(items(moduleName, item))
            quit:item=""
            if '##class(%IPM.Utils.Module).IsDeployed(item) {
                set undeployedItems(item) = ""
            }
        }

        if $data(undeployedItems) {
            write !, "WARNING: ", moduleName, " has items that makedeployed would deploy but are not deployed, so the package ships their source:"
            set item = ""
            for {
                set item = $order(undeployedItems(item))
                quit:item=""
                write !,"    ", item
            }
            set instruction = "Run makedeployed " _ $select((moduleName = ..Module.Name) && 'recurse: moduleName, 1: ..Module.Name _ " -r")
            if $data(params("Deploy","Parameter"), paramValue) && (paramValue '= "") {
                set instruction = instruction _ " -DDeploy.Parameter=" _ paramValue
            }
            write !, instruction, " before packaging to ship deployed code."
        }
    }
    quit
}

Method %MakeDeployed(ByRef pParams) As %Status
{
    set tSC = $$$OK
    try {
        set tVerbose = $get(pParams("Verbose"))
        if '..Module.IsBuild() {
            write:$get(pParams("Verbose"), 1) !, ..Module.Name _ " is installed in " _ ..Module.Mode _ " mode, so its Deploy=""true"" items are not deployed. Deployed code is created only in build mode."
            quit
        }

        // If the recurse parameter is set, then this lifecycle method should recursively deploy all of the
        // module's dependencies marked for deployment
        set recurse = +$get(pParams("Recurse"))

        do ..GetItemsToDeploy(recurse, .pParams, .items)

        // Split items into class and routine arrays
        set tModuleKey = ""
        for {
            set tModuleKey = $order(items(tModuleKey))
            quit:(tModuleKey="")
            set tResourceKey = ""
            for {
                set tResourceKey = $order(items(tModuleKey, tResourceKey))
                quit:(tResourceKey="")
                set tExt = $$$ucase($piece(tResourceKey, ".", *))
                if (tExt = "CLS") {
                    set tDeployClassArray($piece(tResourceKey, ".", 1, *-1)) = ""
                } else {
                    if '##class(%IPM.Utils.Module).IsDeployed(tResourceKey) {
                        set tDeployRtnArray(tResourceKey) = ""
                    }
                }
            }
        }
        if ($data(tDeployRtnArray) || $data(tDeployClassArray)) {
            // Export ships a module's Deployed.xml only if the module is marked, so a recursive
            // deploy marks every module it deploys
            set tModuleKey = ""
            for {
                set tModuleKey = $order(items(tModuleKey))
                quit:(tModuleKey="")
                if tModuleKey = ..Module.Name {
                    set module = ..Module
                } else {
                    set module = ##class(%IPM.Storage.Module).NameOpen(tModuleKey, , .sc)
                    $$$ThrowOnError(sc)
                }
                set module.Deployed = 1
                $$$ThrowOnError(module.%Save())
            }
            if $data(tDeployClassArray) {
                if (tVerbose) {
                    set tClass = ""
                    write !,"The following classes are flagged for deployment:"
                    for {
                        set tClass = $order(tDeployClassArray(tClass))
                        quit:tClass=""
                        write !,$char(9),tClass
                    }
                }
                $$$ThrowOnError($system.OBJ.MakeClassDeployed(.tDeployClassArray))
            }
            if $data(tDeployRtnArray) {
                if (tVerbose) {
                    write !,"The following routines are flagged for deployment:"
                }
                set tRtn = ""
                for {
                    set tRtn = $order(tDeployRtnArray(tRtn))
                    quit:tRtn=""
                    if tVerbose {
                        write !,$char(9),tRtn
                    }
                    $$$ThrowOnError(##class(%Routine).Delete(tRtn,2))
                }
            }
        } elseif tVerbose {
            write !,"No routines or classes to deploy."
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

Method %ApplyUpdateSteps(ByRef pParams) As %Status
{
    set sc = $$$OK
    try {
        if $system.Mirror.IsMember() && $system.Mirror.IsPrimary() {
            write !,"WARNING: You are running update steps on the primary member of a mirror. It is recommended to start the update process on a backup instance to minimize downtime."
        }
        set verbose = $get(pParams("Verbose"))
        // TODO: Add log file param after logging meeting discussion
        $$$ThrowOnError(..Module.HandleAllUpdateSteps(,,verbose))
    } catch e {
        set sc = e.AsStatus()
    }
    quit sc
}

Method OnDetermineResourceDeployability(
	ByRef pParams,
	ByRef pResourceInfo,
	Output pDeploy As %Boolean) As %Status
{
    set tSC = $$$OK
    try {
        if $data(pParams("Deploy","Parameter"),tDeployParameter)#2 && (tDeployParameter '= "") {
            if ($zconvert($piece(pResourceInfo("Name"),".",*), "U") = "CLS") {
                set tClass = $piece(pResourceInfo("Name"),".",1,*-1)
                if $$$comClassDefined(tClass) && $$$defMemberDefined(tClass,$$$cCLASSparameter,tDeployParameter) {
                    // e.g., HSDEPLOY, HSAADEPLOY
                    // This overrides the per-resource setting if defined, including if false.
                    set pDeploy = ($parameter(tClass,tDeployParameter) = 1)
                    quit
                }
            }
        }

        // Note: if the Deploy setting is missing from the module manifest, pResourceInfo("Deploy") will be defined as ""
        if $get(pResourceInfo("Deploy")) = "" {
            set pDeploy = ..#DEPLOYBYDEFAULT
        } else {
            set pDeploy = pResourceInfo("Deploy")
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

/// Helper method to get the relative path to the *file* corresponding to a resource (used in %Reload/%Export).
/// If <var>pExtension</var> is empty, then <var>pResource</var> is interpreted as having an extension.
/// If <var>pExtension</var> is specified, then <var>pResource</var> is intrepreted as not having an extension.
/// Note: does not support .PKG
/// Note: does not yet support CSP/static files resources
Method GetResourceRelativePath(
	pResource As %String,
	pExtension As %String) As %String
{
    // directories do not have an extension, so pResource will be empty
    if ($get(pResource) = "") {
        set tName = pExtension
        set tExtension = ""
    } elseif ($get(pExtension) = "") {
        set tName = $piece(pResource,".",1,*-1)
        set tExtension = $piece(pResource,".",*)
    } else {
        set tName = pResource
        set tExtension = pExtension
    }

    // For static/CSP resources, this is handled separately.
    if ($extract(pResource_pExtension) = "/") {
        quit ""
    }

    // Intentionally does not support PKG - classes must be exported individually.
    set tDirectory = $case(tExtension,
        "ZPM":"",
        "LOC":"localize/",
        "INC":"inc/",
        "MAC":"rtn/",
        "CLS":"cls/",
        "GBL":"gbl/",
        "X12":"i14y/",
        "HL7":"i14y/",
        "LUT":"i14y/",
        "ESD":"i14y/",
        "DTL":"cls/",
        "BPL":"cls/",
        : ""
    )

    set tFile = $case(tExtension,
        "ZPM":"module.xml",
        "LOC":$translate(tName,".%","/")_".xml",
        "INC":$translate(tName,".%","/_")_".inc",
        "MAC":$translate(tName,".%","/_")_".rtn",
        "CLS":$translate(tName,".%","/")_".cls",
        "DTL":$translate(tName,".%","/")_".cls",
        "BPL":$translate(tName,".%","/")_".cls",
        "GBL":$translate(tName,"%,("")","___")_".xml",
        "DFI":$translate(tName,"-","/")_".dfi",
        "":tName,
        : tName _ "." _$$$lcase(tExtension)
    )

    quit tDirectory_tFile
}

Method ExportSingleModule(
	ByRef pResourceArray,
	ByRef pTargetDirectory As %String,
	ByRef pDependencyGraph,
	ByRef pParams,
	pVerbose As %Boolean = 0,
	moduleMode As %IPM.DataType.Mode)
{
    merge tParams = pParams
    set exportPythonDependencies = $get(tParams("ExportPythonDependencies"), 0)

    set tFullResourceName = ""
    for {
        set tFullResourceName = $order(pResourceArray(tFullResourceName),1,tSrcModule)
        if (tFullResourceName = "") {
            quit
        }

        if $get(pResourceArray(tFullResourceName,"Generated")) continue

        // Namespace content ships only if active, since an inactive item was never loaded.
        // Resources copied from the module root ship in every mode.
        set processor = $get(pResourceArray(tFullResourceName,"Processor"))
        set fromRoot = ($extract(tFullResourceName) = "/") || ($isobject(processor) && $parameter(processor, "EXPORTSFROMROOT"))
        if 'fromRoot && '##class(%IPM.General.Mode).Includes($get(pResourceArray(tFullResourceName,"Mode")), moduleMode) {
            continue
        }

        set tName = $piece(tFullResourceName,".",1,*-1)
        set tExt = $piece(tFullResourceName,".",*)
        if '$data(pResourceArray(tFullResourceName,"RelativePath"),tRelativePath) {
            set tRelativePath = ..GetResourceRelativePath(tName,tExt)
        }

        // Set full path for exporting module.xml
        if (tExt = "ZPM") && (tName '= ..Module.Name) {
            set tRelativePath = pDependencyGraph(tName,"Location")_tRelativePath
        } elseif (tSrcModule '= "") && (tSrcModule '= ..Module.Name) {
            set tRelativePath = pDependencyGraph(tSrcModule,"Location")_tRelativePath
        }
        set tFullPath = ##class(%File).NormalizeFilename(pTargetDirectory_tRelativePath)
        set tFullPath = ##class(%File).NormalizeFilenameWithSpaces(tFullPath)

        // Set path for exporting resource
        if ($extract(tName_tExt) = "/") {
            set tRelativePath = tFullResourceName
        }
        set tNode = tSrcModule
        if (tExt = "ZPM") {
            set tNode = tName
        }
        set pParams("ModuleExportPath") = pTargetDirectory_$get(pDependencyGraph(tNode, "Location"))_tRelativePath

        #dim tProcessor As %IPM.ResourceProcessor.Abstract
        if $data(pResourceArray(tFullResourceName,"Processor"),tProcessor) && $isobject(tProcessor) {
            // If this is a python resource but -export-python-deps was not specified, skip this resource
            if 'exportPythonDependencies && (tProcessor.%ClassName(1) = "%IPM.ResourceProcessor.PythonWheel") continue
            kill tItemParams
            merge tItemParams = pResourceArray(tFullResourceName)
            set tItemHandled = 0
            set tSC = tProcessor.OnExportItem(tFullPath,tFullResourceName,.tItemParams,.pParams,.tItemHandled)
            $$$ThrowOnError(tSC)
            if tItemHandled {
                continue
            }
        }
        if ($extract(tFullResourceName) = "/") {
            // Resources with paths are relative to the module root and are simply copied to the export directory.
            set tModule = ##class(%IPM.Storage.Module).NameOpen(tSrcModule,,.tSC)
            $$$ThrowOnError(tSC)

            if (tModule.Root = "") {
                set tSC = $$$ERROR($$$GeneralError,$$$FormatText("No module root configured for '%1'",tSrcModule))
                $$$ThrowOnError(tSC)
            }

            if '##class(%File).DirectoryExists(tModule.Root) {
                set tSC = $$$ERROR($$$GeneralError,$$$FormatText("Directory %2, listed as root for module '%1', does not exist.",tSrcModule,tModule.Root))
                $$$ThrowOnError(tSC)
            }

            set tSourcePath = ##class(%File).NormalizeFilename(tModule.Root_tFullResourceName)
            set tSourcePath = ##class(%File).NormalizeFilenameWithSpaces(tSourcePath)
            set tExportPath = ##class(%File).NormalizeFilename(tFullPath_tFullResourceName)
            set tExportPath = ##class(%File).NormalizeFilenameWithSpaces(tExportPath)
            set tSC = $$$OK
            set tDirectory = ##class(%File).GetDirectory(tExportPath,1)
            if '##class(%File).DirectoryExists(tDirectory) {
                $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(tDirectory))
                write:pVerbose !,"Created ",tDirectory
            }
            if ##class(%File).DirectoryExists(tSourcePath) {
                // NOTE: Does not overlay directories.
                set tSourcePath = ##class(%File).NormalizeDirectory(tSourcePath)
                set tExportPath = ##class(%File).NormalizeDirectory(tExportPath)
                set tSC = ##class(%IPM.Utils.File).CopyDir(tSourcePath,tExportPath, , pVerbose)
                $$$ThrowOnError(tSC)
                write:pVerbose !,tSourcePath," -> ",tExportPath
            } elseif ##class(%File).Exists(tSourcePath) {
                set tGood = ##class(%File).CopyFile(tSourcePath,tExportPath,1,.tReturn)
                if 'tGood {
                    set tSC = $$$ERROR($$$GeneralError,$$$FormatText("Error copying file '%1' to '%2': %3",tSourcePath,tExportPath,tReturn))
                    $$$ThrowOnError(tSC)
                }
                write:pVerbose !,tSourcePath," -> ",tExportPath
            }
        } elseif (tExt = "CLS") || (tExt = "DFI") || (tExt = "PRJ") || ($zconvert($extract(tFullPath,$length(tFullPath)-2,*),"l")="xml") || (##class(%RoutineMgr).UserType(tFullResourceName)) {
            if '##class(%File).Exists(tFullPath) {
                $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(##class(%File).GetDirectory(tFullPath)))
            }
            set tSC = $$Export^%occXMLExport(tFullPath,"-d /diffexport/createdirs",tFullResourceName)
            $$$ThrowOnError(tSC)
            if pVerbose {
                write !,"Exported to ",tFullPath
            }
        } else {
            set tSC = $$Export^%apiRTN(tFullResourceName,tFullPath,"","WNSK\UTF8\","-d /diffexport/createdirs")
            $$$ThrowOnError(tSC)
            if pVerbose {
                write !,"Exported to ",tFullPath
            }
        }
        $$$ThrowOnError(tSC)
    }
}

/// Returns this module followed by its installed transitive dependencies.
/// The root comes first because every caller needs its resources considered before its dependencies'.
Method GetSelfAndDependencyModules() As %ListOfObjects(ELEMENTTYPE="%IPM.Storage.Module") [ Private ]
{
    set modules = ..Module.GetDependencyModules()
    do modules.InsertAt(..Module, 1)
    quit modules
}

/// Returns the lifecycle class whose Final PACKAGING parameter equals pPackaging.
/// pBaseClass is "" when no class claims that value. This is a valid outcome, since packaging values are
/// not constrained to those with a dedicated lifecycle class. Callers decide the fallback.
ClassMethod GetBaseClassForPackaging(
	pPackaging As %String,
	Output pBaseClass As %Dictionary.Classname) As %Status [ Final ]
{
    set tSC = $$$OK
    set pBaseClass = ""
    try {
        set tRes = ##class(%SQL.Statement).%ExecDirect(,
            "select BaseClass from %IPM_Lifecycle.Base_Packaging(?)",
            pPackaging)
        if (tRes.%SQLCODE < 0) {
            $$$ThrowStatus($$$ERROR($$$SQLCode,tRes.%SQLCODE,tRes.%Message))
        }

        if tRes.%Next(.tSC) {
            set pBaseClass = tRes.%Get("BaseClass")
        }
        $$$ThrowOnError(tSC)
    } catch e {
        set pBaseClass = ""
        set tSC = e.AsStatus()
    }
    quit tSC
}

Query Packaging(pPackaging As %String = "") As %SQLQuery [ Final, SqlProc ]
{
    select cp._default as Packaging, cd.Name as BaseClass
    from %Dictionary.CompiledClass cd
    join %Dictionary.CompiledParameter cp
    on cp.Parent = cd.Name
        and cp.Name = 'PACKAGING'
    where cd.Name %STARTSWITH '%IPM.Lifecycle' -- This is a critical assumption for performance reasons. Full ^oddCOM scans are expensive!
        and cd.PrimarySuper [ '~%IPM.Lifecycle.Base~'
        and cp.Final = 1
        and cp.Origin = cd.Name
        and (:pPackaging is null or cp._default = :pPackaging)
}

ClassMethod LoadEnvironmentConfig(paths As %String)
{
    #dim config As %IPM.General.EnvironmentConfig
    set config = ##class(%IPM.General.EnvironmentConfig).%Get(.sc)
    $$$ThrowOnError(sc)
    do config.Clear()
    set paths = $listfromstring(paths, ";")
    set ptr = 0
    while $listnext(paths, ptr, file) {
        set file = $zstrip(file, "<>WC")
        do config.Load(file)
    }
}

}
