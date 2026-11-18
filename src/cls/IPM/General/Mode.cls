Include %IPM.Common

Class %IPM.General.Mode
{

/// Returns the mode for one install or throws the error that stops it.
/// installed is the installed module or "" for a fresh install. request describes the install:
///   request("Name")           the module name for messages when nothing is installed
///   request("Mode")           the mode the user asked for (-dev, -build, -prod, or -DMode), or ""
///   request("ParentMode")     the parent's stored mode for a dependency, or "" for a top-level install
///   request("Force")          1 with -force
///   request("FromRepository") 1 when the module comes from a repository, 0 for load <dir>
///   request("WorkingCopy")    1 when that repository loads a working copy in place (a filesystem repository)
///   request("ReadOnly")       1 when that repository is read-only
///   request("Snapshot")       1 when the version being installed is a snapshot
///   request("Upgrade")        1 when an installed dependency is being replaced, as <method>IsUpgrade</method> decides
///   request("Command")        the command for error messages, such as "load /path/to/mymod" or "install mymod"
///   request("Repository")     the repository name for the read-only message
///   request("PermitDowngrade") 1 when downgrades are permitted
ClassMethod Choose(installed, ByRef request) As %String
{
    set moduleName = $get(request("Name"))
    set storedMode = ""
    if $isobject(installed) {
        set moduleName = installed.Name
        set storedMode = $zconvert(installed.Mode, "L")
    }

    set requestedMode = $zconvert($get(request("Mode")), "L")
    set parentMode = $get(request("ParentMode"))
    set force = $get(request("Force"))
    set fromRepository = $get(request("FromRepository"))
    set workingCopy = $get(request("WorkingCopy"))
    set readOnly = $get(request("ReadOnly"))
    set snapshot = $get(request("Snapshot"))
    set upgrade = $get(request("Upgrade"))
    set command = $get(request("Command"))
    set permitDowngrade = $get(request("PermitDowngrade"))
    set repository = $get(request("Repository"))

    // Top-level install if no parent mode
    set isTopLevel = (parentMode = "")

    // Step 1: Validate top-level requested mode
    if isTopLevel && (requestedMode '= "") {
        do ..Validate(requestedMode)
    }

    // Step 2: Install-over-dev guard (top-level only)
    if isTopLevel && (storedMode = "dev") && fromRepository && 'force && 'permitDowngrade && (moduleName '= $$$IPMModuleName) {
        // Exemption: requested dev with working copy
        if '(requestedMode = "dev" && workingCopy) {
            set msg = moduleName _ " is installed in dev mode and cannot be replaced from a repository without -force. Use `" _ command _ " -prod -force` to replace it with a release."
            $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
        }
    }

    // Step 3: Read-only check
    // Only block a requested dev mode (not stored dev mode)
    if (requestedMode = "dev") && fromRepository && readOnly {
        set msg = moduleName _ " cannot be installed in dev mode from read-only repository " _ repository _ "."
        $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
    }

    // Step 4: Mode-change check
    if (requestedMode '= "") && (storedMode '= "") && (storedMode '= requestedMode) && 'force {
        set msg = moduleName _ " is installed in " _ storedMode _ " mode and cannot change to " _ requestedMode _ " mode without -force. Use `" _ command _ " -" _ requestedMode _ " -force`, or `uninstall " _ moduleName _ "` first."
        $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
    }

    // Step 5: Determine the result
    set result = ""

    // Requested mode wins (for top-level only)
    if isTopLevel && (requestedMode '= "") {
        set result = requestedMode
    }

    // Dependency mode upgrade guard
    if 'isTopLevel && (storedMode = "dev") && upgrade && fromRepository && 'force {
        set msg = "Dependency " _ moduleName _ " is installed in dev mode and cannot be upgraded from a repository. Load the newer version from its working copy first, or use -force."
        $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
    }

    // Stored mode for existing install
    if (result = "") && (storedMode '= "") {
        set result = storedMode
    }

    // Fresh dependency inherits from parent
    if (result = "") && 'isTopLevel {
        set isLocalSnapshot = (snapshot && workingCopy && 'readOnly)
        set result = ..Inherit(parentMode, isLocalSnapshot)
    }

    // Fresh top-level defaults to prod
    if (result = "") {
        set result = "prod"
    }

    quit result
}

/// Returns 1 if installing versionString over installed replaces what is installed: another version, or a snapshot from a repository that is not a working copy.
/// installed is the installed module, or "" for a fresh install.
ClassMethod IsUpgrade(
	installed,
	versionString As %String,
	workingCopy As %Boolean) As %Boolean
{
    if '$isobject(installed) {
        return 0
    }
    if installed.VersionString '= versionString {
        return 1
    }
    return ##class(%IPM.General.SemanticVersion).FromString(versionString).IsSnapshot() && 'workingCopy
}

/// Returns the mode a fresh dependency install gets under a parent installed in parentMode.
/// isLocalSnapshot is 1 for a snapshot loaded from a filesystem repository that is not read-only.
ClassMethod Inherit(parentMode As %String, isLocalSnapshot As %Boolean) As %String
{
    set parentModeLower = $zconvert(parentMode, "L")

    if parentModeLower = "prod" {
        quit "prod"
    }
    if parentModeLower = "build" {
        quit "build"
    }
    if parentModeLower = "dev" {
        if isLocalSnapshot {
            quit "dev"
        }
        quit "prod"
    }

    // Default for unknown parent mode
    quit "prod"
}

/// Returns 1 if modes, a comma-separated list, includes mode. An empty list includes every mode.
ClassMethod Includes(modes As %String, mode As %String) As %Boolean
{
    if modes = "" {
        quit 1
    }

    set modeLower = $zconvert(mode, "L")

    for i=1:1:$length(modes, ",") {
        set piece = $zstrip($piece(modes, ",", i), "<>W")
        set pieceLower = $zconvert(piece, "L")
        if pieceLower = modeLower {
            return 1
        }
    }

    return 0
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
    return ($zconvert(module.Mode, "L") = "build") || ''$get(params("Map"))
}

/// Throws unless mode is dev, build, or prod.
ClassMethod Validate(mode As %String)
{
    set modeLower = $zconvert(mode, "L")
    if (modeLower '= "dev") && (modeLower '= "build") && (modeLower '= "prod") {
        set msg = "Invalid mode '" _ mode _ "'. Use dev, build, or prod."
        $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
    }
}

}
