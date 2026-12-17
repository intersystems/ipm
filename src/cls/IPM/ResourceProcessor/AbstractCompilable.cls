Class %IPM.ResourceProcessor.AbstractCompilable Extends %IPM.ResourceProcessor.Abstract [ Abstract ]
{

/// Description of resource processor class (shown in UI)
Parameter DESCRIPTION As STRING;

/// Comma-separated list of resource attribute names that this processor uses
Parameter ATTRIBUTES As STRING = "CompileAfter,Flags";

Parameter NORMALIZEEXTENSION As BOOLEAN = 1;

/// Comma-separated list of resource names after which this resource should be compiled.
Property CompileAfter As %String(MAXLEN = "");

/// Flags/qualifiers to compile with (overriding any more general defaults); "verbose" added per lifecycle command.
Property Flags As %String(MAXLEN = "") [ InitialExpression = "ck" ];

/// Flags/qualifiers to export items with.
Property ExportFlags As %String(MAXLEN = "");

/// Certain Deployed Resources cannot be compiled directly, but must be compiled from a studio project.
Property CompileFromProject As %Boolean [ InitialExpression = 0 ];

/// Compilable resources (classes, routines, includes) can be individually reloaded and
/// recompiled by sync without a full lifecycle run, so they support sync by default.
/// Non-compilable processors (FileCopy, CSP applications, etc.) keep the default of 0.
Method SupportsSync() As %Boolean
{
    quit 1
}

}
