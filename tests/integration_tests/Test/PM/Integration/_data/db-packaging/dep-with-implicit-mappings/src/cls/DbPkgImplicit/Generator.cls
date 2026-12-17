/// Creates mappings at compile time, as isc.rest's installer does, rather than declaring them.
Class DbPkgImplicit.Generator
{

ClassMethod Setup() [ CodeMode = objectgenerator ]
{
    set routinesDB = ##class(%IPM.Utils.Module).GetRoutineDatabase($namespace)
    $$$ThrowOnError(##class(%IPM.Utils.Module).AddGlobalMapping($namespace, "DbPkgImplicitData", routinesDB))
    $$$ThrowOnError(##class(%IPM.Utils.Module).AddGlobalMapping($namespace, "DbPkgImplicitSub(""mapped"")", routinesDB))
    $$$ThrowOnError(##class(%IPM.Utils.Module).AddRoutineMapping($namespace, "DbPkgImplicitRtn*", "ALL", routinesDB))
    $$$ThrowOnError(##class(%IPM.Utils.Module).AddGlobalMapping($namespace, "DbPkgImplicitTemp", "IRISTEMP"))
    set ^DbPkgImplicitData = "packaged"
    set ^DbPkgImplicitSub("mapped") = "packaged"
    quit $$$OK
}

}
