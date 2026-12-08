Include %IPM.Common

Class %IPM.General.Mode
{

/// Returns the mode for the module named on the command, or throws the error that stops its install.
/// installed is the module's existing %IPM.Storage.Module or "" for a fresh install.
/// requested is the mode from -dev, -build, or -prod, or "". fromRepository is 0 for load <dir>.
/// readOnly and permitDowngrade apply only to a repository install. name and repository are used only in messages.
/// <example>
/// set mode = ##class(%IPM.General.Mode).ChooseTopLevel(installed, "build", 0, 1, 0, 0, "my-module", "my-repo")
/// </example>
ClassMethod ChooseTopLevel(
	installed As %IPM.Storage.Module,
	requested As %String,
	force As %Boolean,
	fromRepository As %Boolean,
	readOnly As %Boolean = 0,
	permitDowngrade As %Boolean = 0,
	name As %String = "",
	repository As %String = "") As %IPM.DataType.Mode
{
    set stored = ..GetStoredMode(installed)
    if $isobject(installed) {
        set name = installed.Name
    }
    set requested = $zconvert(requested, "L")
    if requested '= "" {
        do ..Validate(requested)
    }

    // Installing from a repository over a dev install replaces its working copy. -force alone switches to prod.
    if (stored = "dev") && (requested '= "dev") && fromRepository && 'permitDowngrade && (name '= $$$IPMModuleName) {
        set target = $select(requested '= "": requested, 1: "prod")
        if 'force {
            set msg = name _ " is installed in dev mode, and installing it from a repository replaces its working copy. Run the command again with -dev to stay in dev mode, with -force to switch to " _ target _ " mode and keep what dev mode installed, or uninstall " _ name _ " first for a clean install."
            $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
        }
        set requested = target
    }

    // Only a requested dev mode is refused. A module already in dev mode keeps it.
    if (requested = "dev") && fromRepository && readOnly {
        set msg = "Repository " _ repository _ " is read-only, so " _ name _ " cannot be installed from it in dev mode. Run the command again with -prod or -build, or load " _ name _ " from its working copy with -dev."
        $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
    }

    if (requested '= "") && (stored '= "") && (stored '= requested) && 'force {
        set msg = name _ " is installed in " _ stored _ " mode. Run the command again with -force to change it to " _ requested _ " mode and keep what " _ stored _ " mode installed, or uninstall " _ name _ " first for a clean switch."
        $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
    }

    return $select(requested '= "": requested, stored '= "": stored, 1: "prod")
}

/// Returns the mode for a dependency of a module installed in parentMode, or throws if it cannot be installed.
/// A dependency keeps its stored mode or, on a fresh install, inherits one from parentMode.
/// installed is the dependency's existing %IPM.Storage.Module or "". upgrade is 1 when the install replaces it,
/// as <method>IsUpgrade</method> decides. isLocalSnapshot is as in <method>Inherit</method>.
ClassMethod ChooseForDependency(
	installed As %IPM.Storage.Module,
	parentMode As %IPM.DataType.Mode,
	upgrade As %Boolean,
	isLocalSnapshot As %Boolean) As %IPM.DataType.Mode
{
    set stored = ..GetStoredMode(installed)
    if (stored = "dev") && upgrade {
        set name = installed.Name
        set msg = "Dependency " _ name _ " is installed in dev mode, so it cannot be upgraded. Load the newer version from " _ name _ "'s working copy first, or uninstall " _ name _ "."
        $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
    }
    return $select(stored '= "": stored, 1: ..Inherit(parentMode, isLocalSnapshot))
}

/// Returns the mode installed is stored in, or "" when installed is "".
ClassMethod GetStoredMode(installed As %IPM.Storage.Module) As %IPM.DataType.Mode [ Private ]
{
    return $select($isobject(installed): installed.Mode, 1: "")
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

/// Returns 1 if modes, a stored <class>%IPM.DataType.ModeList</class>, includes mode. An empty list includes every mode.
ClassMethod Includes(
	modes As %IPM.DataType.ModeList,
	mode As %IPM.DataType.Mode) As %Boolean
{
    return (modes = "") || ''$listfind($listfromstring(modes), mode)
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

/// Throws unless mode is dev, build, or prod.
ClassMethod Validate(mode As %String)
{
    if $$$ISERR(##class(%IPM.DataType.Mode).IsValid(mode)) {
        set msg = "Invalid mode '" _ mode _ "'. Use dev, build, or prod."
        $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
    }
}

}
