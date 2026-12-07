Include %IPM.Common

Class %IPM.General.Mode
{

/// Returns the mode for one install or throws the error that stops it.
/// installed is the module's existing %IPM.Storage.Module or "" for a fresh install. request describes the install:
///   request("Name")           the module name for messages when nothing is installed
///   request("Mode")           the mode the user asked for (-dev, -build, or -prod) or "". Ignored for a dependency.
///   request("ParentMode")     the parent's stored mode for a dependency or "" for a top-level install
///   request("Force")          1 with -force. Ignored for a dependency.
///   request("FromRepository") 1 when the module comes from a repository, 0 for load <dir>
///   request("InPlace")        1 when that repository loads the module in place (a filesystem repository)
///   request("ReadOnly")       1 when that repository is read-only
///   request("Snapshot")       1 when the version being installed is a snapshot
///   request("Upgrade")        1 when an installed dependency is being replaced, as IsUpgrade() decides
///   request("Repository")     the repository name for the read-only message
///   request("PermitDowngrade") 1 when downgrades are permitted
ClassMethod Choose(
	installed As %IPM.Storage.Module,
	ByRef request) As %String
{
    set moduleName = $get(request("Name"))
    set storedMode = ""
    if $isobject(installed) {
        set moduleName = installed.Name
        set storedMode = installed.Mode
    }

    set requestedMode = $zconvert($get(request("Mode")), "L")
    set parentMode = $get(request("ParentMode"))
    set force = $get(request("Force"))
    set fromRepository = $get(request("FromRepository"))
    set inPlace = $get(request("InPlace"))
    set readOnly = $get(request("ReadOnly"))
    set snapshot = $get(request("Snapshot"))
    set upgrade = $get(request("Upgrade"))
    set permitDowngrade = $get(request("PermitDowngrade"))
    set repository = $get(request("Repository"))

    set isTopLevel = (parentMode = "")
    // A dependency never takes the requested mode. It keeps its stored mode or inherits its parent's.
    if 'isTopLevel {
        set requestedMode = ""
    }

    // Step 1: Validate requested mode
    if requestedMode '= "" {
        do ..Validate(requestedMode)
    }

    // Step 2: Install-over-dev guard (top-level only). -force alone switches to prod.
    if isTopLevel && (storedMode = "dev") && (requestedMode '= "dev") && fromRepository && 'permitDowngrade && (moduleName '= $$$IPMModuleName) {
        set targetMode = $select(requestedMode '= "": requestedMode, 1: "prod")
        if 'force {
            set msg = moduleName _ " is installed in dev mode, and installing it from a repository replaces its working copy. Run the command again with -dev to stay in dev mode, with -force to switch to " _ targetMode _ " mode and keep what dev mode installed, or uninstall " _ moduleName _ " first for a clean install."
            $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
        }
        set requestedMode = targetMode
    }

    // Step 3: Read-only check
    // Only block a requested dev mode (not stored dev mode)
    if (requestedMode = "dev") && fromRepository && readOnly {
        set msg = "Repository " _ repository _ " is read-only, so " _ moduleName _ " cannot be installed from it in dev mode. Run the command again with -prod or -build, or load " _ moduleName _ " from its working copy with -dev."
        $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
    }

    // Step 4: Mode-change check
    if (requestedMode '= "") && (storedMode '= "") && (storedMode '= requestedMode) && 'force {
        set msg = moduleName _ " is installed in " _ storedMode _ " mode. Run the command again with -force to change it to " _ requestedMode _ " mode and keep what " _ storedMode _ " mode installed, or uninstall " _ moduleName _ " first for a clean switch."
        $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
    }

    // Step 5: Dependency upgrade guard. -force applies only to the module named on the command.
    if 'isTopLevel && (storedMode = "dev") && upgrade {
        set msg = "Dependency " _ moduleName _ " is installed in dev mode, so it cannot be upgraded. Load the newer version from " _ moduleName _ "'s working copy first, or uninstall " _ moduleName _ "."
        $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
    }

    // Step 6: Requested mode, then stored mode, then inherited for a fresh dependency, then prod
    if requestedMode '= "" {
        return requestedMode
    }
    if storedMode '= "" {
        return storedMode
    }
    if 'isTopLevel {
        return ..Inherit(parentMode, snapshot && inPlace && 'readOnly)
    }
    return "prod"
}

/// Returns 1 if installing versionString replaces the copy of the module already in the namespace.
/// installed is the module's existing %IPM.Storage.Module or "" for a fresh install.
/// inPlace is 1 when the repository loads the module in place, as a filesystem repository does.
/// A different version always replaces the existing copy. The same version replaces it only for a snapshot that is not loaded in place.
ClassMethod IsUpgrade(
	installed As %IPM.Storage.Module,
	versionString As %String,
	inPlace As %Boolean) As %Boolean
{
    if '$isobject(installed) {
        return 0
    }
    if installed.VersionString '= versionString {
        return 1
    }
    return ##class(%IPM.General.SemanticVersion).FromString(versionString).IsSnapshot() && 'inPlace
}

/// Returns the mode a fresh dependency install gets under a parent installed in parentMode.
/// isLocalSnapshot is 1 for a snapshot loaded from a filesystem repository that is not read-only.
ClassMethod Inherit(parentMode As %String, isLocalSnapshot As %Boolean) As %String
{
    if parentMode = "build" {
        return "build"
    }
    if (parentMode = "dev") && isLocalSnapshot {
        return "dev"
    }
    return "prod"
}

/// Returns 1 if modes, a comma-separated list, includes mode, a stored lowercase mode. An empty list includes every mode.
ClassMethod Includes(modes As %String, mode As %String) As %Boolean
{
    if modes = "" {
        return 1
    }
    set modeList = $listfromstring(##class(%IPM.DataType.ModeList).Normalize(modes))
    return ''$listfind(modeList, mode)
}

/// Returns 1 if installing module creates resource mappings to the namespace's routine database.
/// Build maps by default, -map (params("Map")) turns mappings on in dev and prod, and -DNoMapping=1 turns them off in every mode.
ClassMethod ShouldMap(
	module As %IPM.Storage.Module,
	ByRef params) As %Boolean
{
    if $get(params("NoMapping")) {
        return 0
    }
    return module.IsBuild() || ''$get(params("Map"))
}

/// Returns 1 if mode is dev, build, or prod, ignoring letter case.
ClassMethod IsValid(mode As %String) As %Boolean
{
    return ''$listfind($listbuild("dev", "build", "prod"), $zconvert(mode, "L"))
}

/// Throws unless mode is dev, build, or prod.
ClassMethod Validate(mode As %String)
{
    if '..IsValid(mode) {
        set msg = "Invalid mode '" _ mode _ "'. Use dev, build, or prod."
        $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
    }
}

}
