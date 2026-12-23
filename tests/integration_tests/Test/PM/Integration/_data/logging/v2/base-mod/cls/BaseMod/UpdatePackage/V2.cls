Include %IPM.Common

/// Update steps run when updating base-mod to 2.0.0.
Class BaseMod.UpdatePackage.V2 Extends %IPM.General.Update.VersionBase
{

/// Returns the update steps that run on every instance.
ClassMethod GetOrderedMethods() As %Library.DynamicArray
{
    Return ["LogStep"]
}

/// Returns the update steps that run on the mirror primary only. There are none.
ClassMethod GetOrderedMethodsPrimaryOnly() As %Library.DynamicArray
{
    Return []
}

/// Logs a single line so tests can check that update steps write to the log files.
ClassMethod LogStep() [ Internal ]
{
    $$$LogLine("This is BaseMod.UpdatePackage.V2::LogStep()")
}

}
