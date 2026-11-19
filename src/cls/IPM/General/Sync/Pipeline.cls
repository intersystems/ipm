/// The incremental-sync pipeline for a dev-mode module. %IPM.Lifecycle.Base's %Sync phase is a
/// thin delegator to Run below; all the sync orchestration and its helpers live here so Base.cls
/// stays a lifecycle hook surface rather than the sync implementation.
Class %IPM.General.Sync.Pipeline [ Abstract ]
{

/// Incrementally sync changed files from disk into the namespace for a dev-mode module.
/// Detects files changed since last load/sync, routes them to resource processors, and recompiles.
/// module is the lifecycle's already-opened, validated module instance; SyncCheckModuleXml may
/// replace it with a freshly-reloaded instance if module.xml changed.
ClassMethod Run(
    module As %IPM.Storage.Module,
    ByRef params) As %Status
{
    set sc = $$$OK
    try {
        set syncStart = $zhorolog
        set verbose = $get(params("Verbose"), 0)
        set processDeletes = $get(params("ProcessDeletes"), 0)
        set runTests = $get(params("RunTests"), 0)

        // Intentional ByRef mutation of caller's array: params("Sync") is the per-module scratch
        // subtree for test-case tracking. Main.Sync reuses the same params array across modules,
        // so without this kill a prior module's ChangedTestCases leak into this module's SyncRunTests.
        kill params("Sync")

        set moduleName = module.Name

        if 'module.IsDev() {
            $$$ThrowStatus($$$ERROR($$$GeneralError, $$$FormatText("Module '%1' is not in dev mode. Sync requires dev mode.", moduleName)))
        }

        set root = ##class(%File).NormalizeDirectory(module.Root)
        if root = "" {
            $$$ThrowStatus($$$ERROR($$$GeneralError, $$$FormatText("Module '%1' has no root directory configured.", moduleName)))
        }

        // Step 1: Check if module.xml changed; reload manifest if so
        set moduleXmlRelPath = ##class(%IPM.Storage.FileHash).NormalizePath("module.xml")
        set moduleXmlPath = root _ "module.xml"
        set moduleXmlChanged = ..SyncCheckModuleXml(.module, moduleXmlPath, moduleXmlRelPath)

        if '##class(%IPM.Storage.FileHash).HasBaseline(moduleName) {
            // Self-heal: establish baseline for modules loaded before this feature
            $$$ThrowOnError(##class(%IPM.Storage.FileHash).StampModule(module))
            do ##class(%IPM.General.Sync.Output).Log(moduleName, "Baseline established. Run sync again to detect changes.")
            quit
        }

        // Deliberately no StampModule here after a manifest reload: it would overwrite every
        // file's hash (including files the user just edited), so ComputeChanges would see
        // current-vs-current and report no changes. Newly-declared resources still get picked up:
        // SyncBuildReverseIndex adds their relPaths to reverseIndex, and ComputeChanges Pass 2
        // reports any with no baseline row as modified.

        // Step 2: Collect scan directories from resource processors, then walk only those.
        // Each processor declares its owned directory via GetSyncDirectory(); sync never
        // touches files outside declared locations.
        set orderedResourceList = module.GetOrderedResourceList()
        do ##class(%IPM.Storage.FileHash).CollectScanDirs(module, .scanDirs)

        set walkStart = $zhorolog
        kill allFiles, allHashes
        $$$ThrowOnError(##class(%IPM.Storage.FileHash).WalkAndHashDirs(root, .scanDirs, .allFiles, .allHashes))

        if verbose {
            set fileCount = ##class(%IPM.General.Sync.Output).CountNodes(.allFiles)
            set dirCount = ##class(%IPM.General.Sync.Output).CountNodes(.scanDirs)
            do ##class(%IPM.General.Sync.Output).Log(moduleName, "Scanned "_fileCount_" file(s) across "_dirCount_" director(ies) in "_$fnumber($zhorolog - walkStart, "", 2)_"s")
        }

        // Step 3: Build reverse index (relPath -> owning resource + processor).
        kill reverseIndex, unsupportedResources, inactiveResources
        do ..SyncBuildReverseIndex(module, orderedResourceList, .reverseIndex, .unsupportedResources, .inactiveResources, .allFiles)

        if verbose {
            // Top-level keys of reverseIndex are the tracked relPaths (subnodes are children).
            set riCount = ##class(%IPM.General.Sync.Output).CountNodes(.reverseIndex)
            do ##class(%IPM.General.Sync.Output).Log(moduleName, "Tracking "_riCount_" path(s) across "_orderedResourceList.Count()_" resource(s)")
        }

        // Step 4: Compute disk changes vs baseline. module.xml is owned by SyncCheckModuleXml
        // above and is deliberately excluded by ComputeChanges, so it never appears in
        // modified/deleted here.
        // retried is the subset of modified that ComputeChanges forced back in after a previous
        // failed sync; testPending is the same for files an earlier sync applied without running
        // their tests, and is only populated when this sync runs tests. Both are reported below and
        // otherwise handled as normal modifications from here on.
        $$$ThrowOnError(##class(%IPM.Storage.FileHash).ComputeChanges(module, .modified, .deleted, .reverseIndex, .allFiles, .allHashes, .retried, runTests, .testPending))

        // Falls through when only deletes exist and processDeletes=1
        if '$data(modified) && ('$data(deleted) || 'processDeletes) {
            do ##class(%IPM.General.Sync.Output).Log(moduleName, "Nothing to sync.")
            if '$data(modified) && $data(deleted) && 'processDeletes {
                set delCount = ##class(%IPM.General.Sync.Output).CountNodes(.deleted)
                write !, "  ", delCount, " deleted file(s) detected but not applied. Use -delete to remove from server."
                do ##class(%IPM.General.Sync.Summary).AddWarning(moduleName, delCount _ " deleted file(s) detected but not applied; use -delete to remove from server.")
            }
            // module.xml can change without producing any routed file change; commit its new hash
            // here so the next sync doesn't re-detect it. PrintTail emits the reload warning.
            if moduleXmlChanged {
                do ..SyncCommitModuleXml(module, moduleXmlPath, moduleXmlRelPath)
            }
            // preloadResources is deliberately undefined: nothing was routed, so nothing to warn about.
            do ##class(%IPM.General.Sync.Output).PrintTail(moduleName, verbose, moduleXmlChanged, syncStart, .unsupportedResources, .inactiveResources, .preloadResources)
            quit
        }

        if $data(retried) {
            do ##class(%IPM.General.Sync.Output).Log(moduleName, "Retrying "_##class(%IPM.General.Sync.Output).CountNodes(.retried)_" file(s) from a previous failed sync.")
        }

        if $data(testPending) {
            do ##class(%IPM.General.Sync.Output).Log(moduleName, "Running tests for "_##class(%IPM.General.Sync.Output).CountNodes(.testPending)_" file(s) synced earlier without -test.")
        }

        // Step 5: Partition changes by owning resource
        kill syncByResource, unrouted
        do ..SyncRoutePathSet(.modified, .reverseIndex, "modified", .syncByResource, .unrouted)
        if processDeletes {
            do ..SyncRoutePathSet(.deleted, .reverseIndex, "deleted", .syncByResource, .unrouted)
        }
        // A changed file that maps to no resource cannot be synced. Report it and drop it from
        // modified/deleted before step 9, so its hash is not committed and the next sync detects it
        // again rather than reporting success over a permanently dropped edit.
        do ..SyncReportUnroutedPaths(moduleName, .unrouted, .modified, .deleted)
        do ..SyncCollectPreloadResources(.syncByResource, .preloadResources)

        // Step 6: Dispatch OnSync to each processor; load unhandled compilable files
        if verbose {
            do ##class(%IPM.General.Sync.Output).Log(moduleName, "Dispatching to "_##class(%IPM.General.Sync.Output).CountNodes(.syncByResource)_" resource(s)")
        }
        $$$ThrowOnError(..SyncDispatchProcessors(module, root, verbose, .syncByResource, .params, .loadItems))

        // Step 7: Compile the full resource set to pick up dependent recompiles
        if loadItems > 0 {
            $$$ThrowOnError(..SyncCompile(module, orderedResourceList, verbose, .params))
        }

        // Step 8: Delete server-side documents for removed files, then recompile
        if processDeletes && ($data(deleted) > 1) {
            do ..SyncApplyDeletes(moduleName, .deleted, .reverseIndex, .syncByResource, verbose)
            $$$ThrowOnError(..SyncCompile(module, orderedResourceList, verbose, .params))
        }

        // Step 9: Commit new hashes on success (skipped on error so next sync re-detects).
        // Done before running tests below so a test failure doesn't prevent the file-sync
        // outcome from being committed and reported — file sync and test results are independent.
        $$$ThrowOnError(##class(%IPM.Storage.FileHash).CommitChanges(module, .modified, .deleted, processDeletes, runTests))
        // Past this point the change set is recorded as synced, so the error handler below must not
        // flag it for retry: anything that fails from here on (a failing test in step 10) says
        // nothing about whether the files landed.
        set committed = 1

        // The hashes are committed, so flag the test-owned paths to keep them in the change set:
        // the next sync with -test forces them through and runs their tests (see FileHash's
        // TestPending property).
        if 'runTests {
            do ..SyncCollectTestPaths(.modified, .reverseIndex, .testPaths)
            if $data(testPaths) {
                set markSC = ##class(%IPM.Storage.FileHash).MarkTestPending(moduleName, .testPaths)
                if $$$ISERR(markSC) {
                    write !, "WARNING: could not flag synced test file(s) to be tested by the next sync -test: ", $system.Status.GetOneErrorText(markSC)
                }
            }
        }
        if moduleXmlChanged {
            do ..SyncCommitModuleXml(module, moduleXmlPath, moduleXmlRelPath)
        }

        set modCount = 0
        set key = ""
        for {
            set key = $order(modified(key))
            quit:key=""
            set modCount = modCount + 1
            write !, "  Updated: ", key
            do ##class(%IPM.General.Sync.Summary).RecordFile(moduleName, key, "Updated")
        }
        set delCount = 0
        if processDeletes {
            set key = ""
            for {
                set key = $order(deleted(key))
                quit:key=""
                set delCount = delCount + 1
                write !, "  Deleted: ", key
                do ##class(%IPM.General.Sync.Summary).RecordFile(moduleName, key, "Deleted")
            }
        }
        do ##class(%IPM.General.Sync.Output).Log(moduleName, "Sync complete: "_modCount_" file(s) updated"_$select(delCount>0:", "_delCount_" deleted", 1:"")_".")

        // Report the deferral, not just record it: "I edited a test and synced, and nothing ran" is
        // exactly the confusion this is here to prevent.
        if 'runTests, $data(testPaths) {
            write !, "  ", ##class(%IPM.General.Sync.Output).CountNodes(.testPaths), " test file(s) synced without running tests; they will run on the next sync with -test."
        }

        do ##class(%IPM.General.Sync.Output).PrintTail(moduleName, verbose, moduleXmlChanged, syncStart, .unsupportedResources, .inactiveResources, .preloadResources)

        // File sync is committed and reported. Mark success before running tests so a fatal
        // test failure below is reported as a test failure, not a sync error, in the summary.
        do ##class(%IPM.General.Sync.Summary).MarkSyncOK(moduleName)

        // Step 10: Run changed test-phase tests if -test flag is set (after sync is reported)
        if runTests {
            $$$ThrowOnError(..SyncRunTests(orderedResourceList, verbose, .params))
        }

    } catch e {
        set sc = e.AsStatus()
        // Step 9 never ran, so no hash was committed and the baseline still describes the last
        // successfully-synced content — while the namespace holds whatever this attempt left behind.
        // Fixing the file by reverting it would hash back to the baseline and go unnoticed, so flag
        // what was being applied and let the next sync force it through.
        // Reported as a warning, never thrown: it must not replace the error that got us here.
        if '$get(committed, 0), $data(modified) || $data(deleted) {
            set markSC = ##class(%IPM.Storage.FileHash).MarkFailed(module, .modified, .deleted, $get(processDeletes, 0))
            if $$$ISERR(markSC) {
                write !, "WARNING: could not flag the failed sync's files for retry: ", $system.Status.GetOneErrorText(markSC)
            }
        }
    }
    quit sc
}

/// Check if module.xml changed and reload the manifest if so.
/// Returns 1 if module.xml changed and was reloaded, 0 otherwise.
/// On reload, replaces module with the freshly-opened instance.
ClassMethod SyncCheckModuleXml(
    ByRef module As %IPM.Storage.Module,
    moduleXmlPath As %String,
    moduleXmlRelPath As %String) As %Boolean [ Private ]
{
    if '##class(%File).Exists(moduleXmlPath) {
        quit 0
    }
    set existing = ##class(%IPM.Storage.FileHash).OpenByPath(module.Name, moduleXmlRelPath, .openSC)
    $$$ThrowOnError(openSC)
    if '$isobject(existing) {
        quit 0
    }
    set newHash = $$$lcase(##class(%File).SHA1Hash(moduleXmlPath, 1))
    if newHash = existing.Hash {
        quit 0
    }
    $$$ThrowOnError($system.OBJ.Load(moduleXmlPath, "-d"))
    set module = ##class(%IPM.Storage.Module).NameOpen(module.Name, , .openSC)
    $$$ThrowOnError(openSC)
    quit 1
}

/// Build a reverse index: normalizedRelPath -> resource name, Processor, Resource object.
/// Used by SyncRoutePathSet to map changed files back to their owning resource processors.
/// Skips resources whose processor does not support sync — those are collected in
/// unsupportedResources(resourceName)="" for informational display.
/// Resources not active in the module's mode are skipped too. Those whose processor supports
/// sync are collected in inactiveResources(resourceName)="", since their edits are not synced.
ClassMethod SyncBuildReverseIndex(module As %IPM.Storage.Module, orderedResourceList As %ListOfObjects, ByRef reverseIndex, Output unsupportedResources, Output inactiveResources, ByRef allFiles) [ Private ]
{
    kill unsupportedResources, inactiveResources
    // docToResource maps server document names (e.g. "SyncTest.SuperClass.CLS") to the
    // resource that owns them. This lets us map relPath → owner in O(1) below.
    kill docToResource
    set key = ""
    for {
        set resource = orderedResourceList.GetNext(.key)
        quit:key=""

        if '$isobject(resource.Processor) {
            continue
        }
        // Record an inactive resource's files so they stay out of the index
        // even where another resource's directory scan reaches them.
        if 'resource.IsInMode() {
            if resource.Processor.SupportsSync() {
                set inactiveResources(resource.Name) = ""
            }
            kill childArr
            // A resource whose contents can't be resolved has no known files to keep out
            if $$$ISERR(resource.ResolveChildren(.childArr)) {
                continue
            }
            set childName = ""
            for {
                set childName = $order(childArr(childName))
                quit:childName=""
                set relPath = $get(childArr(childName, "RelativePath"))
                if relPath = "" {
                    set relPath = resource.Processor.OnItemRelativePath(childName)
                }
                if relPath '= "" {
                    set inactivePaths(##class(%IPM.Storage.FileHash).NormalizePath(relPath)) = ""
                }
            }
            // A package that was never loaded resolves to no children, so keep out its directory too
            set inactiveDir = ..SyncResourceDirectory(resource)
            if inactiveDir '= "" {
                set prefix = ##class(%IPM.Storage.FileHash).NormalizePath(inactiveDir _ "/")
                set dirRelPath = prefix
                for {
                    set dirRelPath = $order(allFiles(dirRelPath))
                    if (dirRelPath = "") || ($extract(dirRelPath, 1, $length(prefix)) '= prefix) {
                        quit
                    }
                    set inactivePaths(dirRelPath) = ""
                }
            }
            continue
        }

        if 'resource.Processor.SupportsSync() {
            set unsupportedResources(resource.Name) = ""
            continue
        }

        // ResolveChildren returns childArr keyed by document name (server-side identifier).
        kill childArr
        set childSC = resource.ResolveChildren(.childArr)
        if $$$ISERR(childSC) {
            // Non-fatal: other resources can still sync. Warn rather than failing silently,
            // since this resource's files end up untracked and its edits are dropped.
            set errText = $system.Status.GetOneErrorText(childSC)
            write !, "WARNING: could not resolve contents of resource ", resource.Name, ": ", errText
            do ##class(%IPM.General.Sync.Summary).AddWarning(module.Name, "Could not resolve contents of resource " _ resource.Name _ "; its files are not tracked by this sync: " _ errText)
            continue
        }

        set childName = ""
        for {
            set childName = $order(childArr(childName))
            quit:childName=""
            // Keyed canonically: the storedPaths fallback below looks these up with a name from
            // RelPathToDocName ("Foo.Bar.CLS"), while ResolveChildren yields "Foo.Bar.cls".
            set canonicalChildName = ##class(%IPM.Storage.FileHash).CanonicalDocName(childName)
            set docToResource(canonicalChildName) = resource.Name
            set docToResource(canonicalChildName, "Processor") = resource.Processor
            set docToResource(canonicalChildName, "Resource") = resource
            set docToResource(canonicalChildName, "DocName") = childName

            // A resource added since the last %Compile has no baseline row yet, so GetStoredPaths
            // below won't find it. Map its relPath directly.
            set relPath = $get(childArr(childName, "RelativePath"))
            if relPath = "" {
                set relPath = resource.Processor.OnItemRelativePath(childName)
            }
            if relPath '= "" {
                set normalizedRelPath = ##class(%IPM.Storage.FileHash).NormalizePath(relPath)
                set reverseIndex(normalizedRelPath) = resource.Name
                set reverseIndex(normalizedRelPath, "Processor") = resource.Processor
                set reverseIndex(normalizedRelPath, "Resource") = resource
                // Authoritative document name for this path. RelPathToDocName can only guess it
                // from conventional prefix directories, so it is wrong for any resource with a
                // custom Directory; SyncApplyDeletes prefers this value when present.
                set reverseIndex(normalizedRelPath, "DocName") = childName
                set claimedPaths(normalizedRelPath) = ""
            }
        }

        // Directory-based resources (e.g. test dirs) own all files under their declared
        // directory. Prefix-scan allFiles to map every file under that dir to this resource.
        set syncDir = resource.Processor.GetSyncDirectory()
        if syncDir '= "" {
            set prefix = ##class(%IPM.Storage.FileHash).NormalizePath(syncDir _ "/")
            set prefixLen = $length(prefix)
            set dirRelPath = prefix
            for {
                set dirRelPath = $order(allFiles(dirRelPath))
                quit:dirRelPath=""
                quit:($extract(dirRelPath, 1, prefixLen) '= prefix)
                if '$data(reverseIndex(dirRelPath)) {
                    set reverseIndex(dirRelPath) = resource.Name
                    set reverseIndex(dirRelPath, "Processor") = resource.Processor
                    set reverseIndex(dirRelPath, "Resource") = resource
                }
            }
        }
    }
    set relPath = ""
    for {
        set relPath = $order(inactivePaths(relPath))
        quit:relPath=""
        // An active resource naming the file itself, such as a class inside an inactive package, keeps it
        if '$data(claimedPaths(relPath)) {
            kill reverseIndex(relPath)
        }
    }

    // Catch compilable files in the baseline not reachable via ResolveChildren.
    kill storedPaths
    do ##class(%IPM.Storage.FileHash).GetStoredPaths(module.Name, .storedPaths)
    set relPath = ""
    for {
        set relPath = $order(storedPaths(relPath))
        quit:relPath=""

        if $data(reverseIndex(relPath)) {
            continue
        }

        set docName = ##class(%IPM.Storage.FileHash).RelPathToDocName(relPath)
        if docName = "" {
            continue
        }
        // docToResource is keyed by CanonicalDocName, and an exact-match subscript lookup that
        // differs only in extension case silently misses, so canonicalize before looking up.
        set canonicalDocName = ##class(%IPM.Storage.FileHash).CanonicalDocName(docName)
        if '$data(docToResource(canonicalDocName)) {
            continue
        }

        set reverseIndex(relPath) = docToResource(canonicalDocName)
        set reverseIndex(relPath, "Processor") = docToResource(canonicalDocName, "Processor")
        set reverseIndex(relPath, "Resource") = docToResource(canonicalDocName, "Resource")
        // Prefer the resource's own spelling of the document name over the one derived from the
        // path: SyncApplyDeletes passes this straight to the server, and the derived form differs
        // in extension case.
        set reverseIndex(relPath, "DocName") = $get(docToResource(canonicalDocName, "DocName"), docName)
    }
}

/// Returns the directory that holds every file of resource, relative to the module root, such as the directory of a path-style resource or of a package's member files.
/// Returns "" when its files share a directory with other resources.
ClassMethod SyncResourceDirectory(resource As %IPM.Storage.ResourceReference) As %String [ Private ]
{
    if $extract(resource.Name) = "/" {
        return resource.Processor.GetSyncDirectory()
    }
    if $zconvert($piece(resource.Name, ".", *), "U") '= "PKG" {
        return ""
    }
    // The processor maps a member name to its file, so a placeholder member gives the package's directory
    set memberPath = resource.Processor.OnItemRelativePath($piece(resource.Name, ".", 1, *-1) _ ".Member.CLS")
    return $piece(##class(%IPM.Storage.FileHash).NormalizePath(memberPath), "/", 1, *-1)
}

/// Collect the names of preloaded resources among a routed change set, so the caller can warn
/// that syncing them recompiled the code without re-running the bootstrap it participates in.
ClassMethod SyncCollectPreloadResources(
    ByRef syncByResource,
    Output preloadResources) [ Private ]
{
    kill preloadResources
    set resName = ""
    for {
        set resName = $order(syncByResource(resName))
        quit:resName=""
        if '$data(syncByResource(resName, "Resource"), resource) {
            continue
        }
        if $isobject(resource) && resource.Preload {
            set preloadResources(resName) = ""
        }
    }
}

/// Collect the changed paths whose owning resource is a test resource that runs in the "test" phase,
/// so a sync that isn't running tests can flag them as pending (see FileHash's TestPending property).
/// Restricted to "test"-phase resources, the only ones sync -test runs: a verify-only resource's
/// files would stay flagged forever.
ClassMethod SyncCollectTestPaths(
    ByRef modified,
    ByRef reverseIndex,
    Output testPaths) [ Private ]
{
    kill testPaths
    set relPath = ""
    for {
        set relPath = $order(modified(relPath))
        quit:relPath=""
        if '$data(reverseIndex(relPath, "Processor"), processor) {
            continue
        }
        if '$isobject(processor) || 'processor.%IsA("%IPM.ResourceProcessor.Test") {
            continue
        }
        if '$listfind(processor.Phase, "test") {
            continue
        }
        set testPaths(relPath) = ""
    }
}

/// Route a set of changed paths to their owning resources, categorized by type (modified/deleted).
/// Only sync-supporting resources appear in reverseIndex, so no filtering needed here.
ClassMethod SyncRoutePathSet(
    ByRef paths,
    ByRef reverseIndex,
    category As %String,
    ByRef syncByResource,
    ByRef unrouted) [ Private ]
{
    set relPath = ""
    for {
        set relPath = $order(paths(relPath))
        quit:relPath=""

        if '$data(reverseIndex(relPath)) {
            // The caller reports these and withholds their hashes so the change isn't lost.
            // Accumulated across both calls.
            set unrouted(category, relPath) = ""
            continue
        }
        set resName = reverseIndex(relPath)
        set syncByResource(resName, category, relPath) = ""
        set syncByResource(resName, "Processor") = reverseIndex(relPath, "Processor")
        set syncByResource(resName, "Resource") = reverseIndex(relPath, "Resource")
    }
}

/// Report changed files that routed to no resource and remove them from the change sets, so their
/// hashes are not committed in step 9 and the next sync detects them again.
ClassMethod SyncReportUnroutedPaths(
    moduleName As %String,
    ByRef unrouted,
    ByRef modified,
    ByRef deleted) [ Private ]
{
    set count = 0
    set category = ""
    for {
        set category = $order(unrouted(category))
        quit:category=""
        set relPath = ""
        for {
            set relPath = $order(unrouted(category, relPath))
            quit:relPath=""
            set count = count + 1
            write !, "WARNING: no resource owns ", relPath, "; change not synced."
            if category = "modified" {
                kill modified(relPath)
            } else {
                kill deleted(relPath)
            }
        }
    }
    if count > 0 {
        do ##class(%IPM.General.Sync.Summary).AddWarning(moduleName, count _ " changed file(s) matched no resource and were not synced; they will be re-detected on the next sync.")
    }
}

/// Call OnSync on each processor, then load any unhandled compilable files.
/// Returns the number of files loaded (used to decide whether SyncCompile is needed).
/// If a processor sets handled=1 in OnSync, it fully owns the sync for that resource
/// (e.g. Test reloads its own way). Otherwise the default path loads+compiles each file.
ClassMethod SyncDispatchProcessors(
    module As %IPM.Storage.Module,
    root As %String,
    verbose As %Boolean,
    ByRef syncByResource,
    ByRef params,
    Output loadItems As %Integer = 0) As %Status [ Private ]
{
    set sc = $$$OK
    try {
        set resName = ""
        for {
            set resName = $order(syncByResource(resName))
            quit:resName=""

            if '$data(syncByResource(resName, "Processor")) {
                continue
            }
            set processor = syncByResource(resName, "Processor")

            kill resModified, resDeleted
            merge resModified = syncByResource(resName, "modified")
            merge resDeleted = syncByResource(resName, "deleted")

            set handled = 0
            $$$ThrowOnError(processor.OnSync(.resModified, .resDeleted, .params, .handled))

            if handled || 'processor.%IsA("%IPM.ResourceProcessor.AbstractCompilable") {
                continue
            }

            // Default: load each changed file; SyncCompile will do a full compile with u-flag
            set loadRelPath = ""
            for {
                set loadRelPath = $order(resModified(loadRelPath))
                quit:loadRelPath=""

                set fullPath = ##class(%File).NormalizeFilename(loadRelPath, root)
                if ##class(%File).Exists(fullPath) {
                    set loadFlags = $select(verbose:"d", 1:"-d")
                    $$$ThrowOnError($system.OBJ.Load(fullPath, loadFlags _ "c"))
                    set loadItems = loadItems + 1
                }
            }
        }
    } catch e {
        set sc = e.AsStatus()
    }
    quit sc
}

/// Delete server-side documents for compilable deleted files.
/// Guards skip paths with no owner, no processor, or non-compilable processors — those are
/// handled elsewhere (unsupported warnings) or aren't server-side documents at all.
ClassMethod SyncApplyDeletes(
    moduleName As %String,
    ByRef deleted,
    ByRef reverseIndex,
    ByRef syncByResource,
    verbose As %Boolean) As %Status [ Private ]
{
    set sc = $$$OK
    set relPath = ""
    for {
        set relPath = $order(deleted(relPath))
        quit:relPath=""

        if '$data(reverseIndex(relPath)) {
            continue
        }
        set resName = reverseIndex(relPath)
        if '$data(syncByResource(resName, "Processor")) {
            continue
        }
        set processor = syncByResource(resName, "Processor")
        if 'processor.%IsA("%IPM.ResourceProcessor.AbstractCompilable") {
            continue
        }
        set docName = $get(reverseIndex(relPath, "DocName"))
        if docName = "" {
            set docName = ##class(%IPM.Storage.FileHash).RelPathToDocName(relPath)
        }
        if docName '= "" {
            set delFlags = $select(verbose:"d", 1:"-d")
            set delSC = $system.OBJ.Delete(docName, delFlags)
            // Non-fatal: the SyncCompile pass that follows will surface any compilation errors
            // caused by the still-present document. Aborting here would leave remaining deletions
            // unapplied and make the overall error harder to diagnose.
            if $$$ISERR(delSC) {
                set errText = $system.Status.GetOneErrorText(delSC)
                write !, "WARNING: could not delete ", docName, ": ", errText
                do ##class(%IPM.General.Sync.Summary).AddWarning(moduleName, "Could not delete " _ docName _ ": " _ errText)
                set sc = $$$ADDSC(sc, delSC)
            }
        }
    }
    quit sc
}

/// Run test-phase tests for changed test case classes recorded in params("Sync","ChangedTestCases").
/// Resolves each changed class to exactly one owning resource first, then dispatches one batched
/// RunTest call per resource (via OnSyncRunTests) instead of one call per class — avoids N separate
/// reload/compile/run cycles when several test classes in the same resource changed together.
ClassMethod SyncRunTests(
    orderedResourceList As %ListOfObjects,
    verbose As %Boolean,
    ByRef params) As %Status [ Private ]
{
    set sc = $$$OK
    try {
        // Step 1: index the module's test resources by position, and by the resource Name that
        // OnSync recorded against each changed class.
        kill testResources, byName
        set resCount = 0
        set testKey = ""
        for {
            set testResource = orderedResourceList.GetNext(.testKey)
            quit:testKey=""

            if '$isobject(testResource.Processor) {
                continue
            }
            if 'testResource.Processor.%IsA("%IPM.ResourceProcessor.Test") {
                continue
            }
            set resCount = resCount + 1
            set testResources(resCount) = testResource
            set byName(testResource.Name, resCount) = ""
        }

        // Step 2: assign each changed class to exactly one resource:
        // byResource(resourceIndex, className) = "".
        // Several UnitTest resources may point at the same directory and differ only by Package, so
        // the Name recorded by OnSync can match more than one of them, and dispatching to every
        // match would run the class once per sharing resource. Prefer the resource whose
        // Package/Class covers the class; fall back to the first resource with that Name (e.g. for a
        // class outside every declared package) so it still runs somewhere.
        kill byResource
        set className = ""
        for {
            set className = $order(params("Sync", "ChangedTestCases", className), 1, owningResource)
            quit:className=""
            set target = ""
            set idx = ""
            for {
                set idx = $order(byName(owningResource, idx))
                quit:idx=""
                if testResources(idx).Processor.OwnsClassName(className) {
                    set target = idx
                    quit
                }
            }
            if target = "" {
                set target = $order(byName(owningResource, ""))
            }
            if target = "" {
                continue
            }
            set byResource(target, className) = ""
        }

        // Step 3: one OnSyncRunTests call per resource
        for idx = 1:1:resCount {
            if '$data(byResource(idx)) {
                continue
            }
            set testResource = testResources(idx)
            if '$listfind(testResource.Processor.Phase, "test") {
                set skipClassName = ""
                for {
                    set skipClassName = $order(byResource(idx, skipClassName))
                    quit:skipClassName=""
                    write:verbose !, "Skipping verify-scoped test: ", skipClassName, " (use 'verify' to run)"
                    do ##class(%IPM.General.Sync.Summary).AddSkipped(testResource.Module.Name, skipClassName)
                }
                continue
            }
            kill classInfo
            merge classInfo = byResource(idx)
            kill testParams
            merge testParams = params
            $$$ThrowOnError(testResource.Processor.OnSyncRunTests(.classInfo, .testParams))
        }
    } catch e {
        set sc = e.AsStatus()
    }
    quit sc
}

/// Commit the current module.xml hash to the baseline.
ClassMethod SyncCommitModuleXml(
    module As %IPM.Storage.Module,
    moduleXmlPath As %String,
    moduleXmlRelPath As %String) [ Private ]
{
    kill moduleXmlMod, emptyDel
    set moduleXmlMod(moduleXmlRelPath) = $$$lcase(##class(%File).SHA1Hash(moduleXmlPath, 1))
    set commitSC = ##class(%IPM.Storage.FileHash).CommitChanges(module, .moduleXmlMod, .emptyDel, 0)
    if $$$ISERR(commitSC) {
        // Non-fatal: the next sync will re-detect module.xml as changed and reload the manifest again.
        write !, "WARNING: failed to record module.xml hash: ", $system.Status.GetOneErrorText(commitSC)
    }
}

/// Recompile all compilable resources in the module to catch dependents invalidated by
/// changes loaded in SyncDispatchProcessors. Skips CompileFromProject resources — those are
/// deployed code loaded via Studio project files (.prj); compiling them individually would
/// fail because deployed classes have no source in the routine database.
ClassMethod SyncCompile(module As %IPM.Storage.Module, orderedResourceList As %ListOfObjects, verbose As %Boolean = 0, ByRef params) As %Status [ Private ]
{
    set sc = $$$OK
    try {
        kill compileArray

        set key = ""
        for {
            set resource = orderedResourceList.GetNext(.key)
            quit:key=""

            if '$isobject(resource.Processor) {
                continue
            }
            if 'resource.Processor.%IsA("%IPM.ResourceProcessor.AbstractCompilable") {
                continue
            }
            if 'resource.IsActive("Compile") {
                continue
            }
            if resource.Processor.CompileFromProject {
                continue
            }

            kill oneResourceList
            set oneResourceList(resource.Name) = ""
            set resSC = resource.ResolveChildren(.oneResourceList)
            if $$$ISERR(resSC) {
                // Non-fatal: the rest of the module still compiles. Warn, since this resource's
                // classes are left out of the compile set and may stay stale.
                set errText = $system.Status.GetOneErrorText(resSC)
                write !, "WARNING: could not resolve contents of resource ", resource.Name, " for compilation: ", errText
                do ##class(%IPM.General.Sync.Summary).AddWarning(module.Name, "Could not resolve contents of resource " _ resource.Name _ " for compilation; it was not recompiled: " _ errText)
                continue
            }

            set childKey = ""
            for {
                set childKey = $order(oneResourceList(childKey))
                quit:childKey=""
                set ext = $zconvert($piece(childKey, ".", *), "U")
                if ext = "CLS" {
                    set className = $piece(childKey, ".", 1, *-1)
                    if '$$$comClassDefined(className) {
                        continue
                    }
                }
                set compileArray(childKey) = ""
            }
        }

        if $data(compileArray) > 1 {
            set flags = $select(verbose:"d", 1:"-d") _ "cku"
            set sc = ##class(%IPM.Utils.LegacyCompat).UpdateSuperclassAndCompile(.compileArray, .flags)
        }
    } catch e {
        set sc = e.AsStatus()
    }
    quit sc
}

}
