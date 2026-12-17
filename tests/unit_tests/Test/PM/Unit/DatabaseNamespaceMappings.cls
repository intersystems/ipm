Class Test.PM.Unit.DatabaseNamespaceMappings Extends %UnitTest.TestCase
{

/// Mappings to the routines database are copied, named as ApplyModuleMappings parses them.
Method TestCopiesRoutinesDatabaseMappings()
{
    set rows = [
        {"kind": "PKG", "name": "%pkg.x", "type": "", "database": "CODE"},
        {"kind": "GBL", "name": "oddPKG(\"%pkg.x\")", "type": "", "database": "CODE"},
        {"kind": "RTN", "name": "Foo*_MAC", "type": "MAC", "database": "CODE"},
        {"kind": "RTN", "name": "Inc*_INC", "type": "INC", "database": "CODE"},
        {"kind": "RTN", "name": "Bar*", "type": "", "database": "CODE"}
    ]
    set result = ##class(%IPM.Lifecycle.Database.NamespaceMappings).Classify(rows, "CODE", "DATA", [])
    do $$$AssertEquals(result.copy.%ToJSON(), ["%pkg.x.PKG", "oddPKG(\"%pkg.x\").GBL", "Foo*.MAC", "Inc*.INC", "Bar*."].%ToJSON())
    do $$$AssertEquals(result.skipped.%Size(), 0)
}

/// IPM's own mappings and mappings to the globals database are dropped without being listed.
Method TestSkipsSilently()
{
    set rows = [
        {"kind": "PKG", "name": "%IPM", "type": "", "database": "IRISSYS"},
        {"kind": "RTN", "name": "%IPM.*", "type": "", "database": "IRISSYS"},
        {"kind": "GBL", "name": "IPM.Repo.DefinitionD", "type": "", "database": "OTHER"},
        {"kind": "GBL", "name": "oddPKG", "type": "", "database": "DATA"}
    ]
    set result = ##class(%IPM.Lifecycle.Database.NamespaceMappings).Classify(rows, "CODE", "DATA", [])
    do $$$AssertEquals(result.copy.%Size(), 0)
    do $$$AssertEquals(result.skipped.%Size(), 0)
}

/// A name the root or a dependency already declares as a <Mapping> is left to the declared one.
Method TestDeclaredNameNotCopied()
{
    set rows = [{"kind": "GBL", "name": "Foo", "type": "", "database": "CODE"}]
    set result = ##class(%IPM.Lifecycle.Database.NamespaceMappings).Classify(rows, "CODE", "DATA", ["Foo.GBL"])
    do $$$AssertEquals(result.copy.%Size(), 0)
    do $$$AssertEquals(result.skipped.%Size(), 0)
}

/// Mappings to other databases, global range mappings and unsupported routine types are listed.
Method TestListsSkipped()
{
    set rows = [
        {"kind": "GBL", "name": "Config", "type": "", "database": "CFG"},
        {"kind": "GBL", "name": "X(1):(5)", "type": "", "database": "CODE"},
        {"kind": "RTN", "name": "Y*_INT", "type": "INT", "database": "CODE"}
    ]
    set result = ##class(%IPM.Lifecycle.Database.NamespaceMappings).Classify(rows, "CODE", "DATA", [])
    do $$$AssertEquals(result.copy.%Size(), 0)
    set expected = [
        {"kind": "GBL", "name": "Config", "database": "CFG", "reason": "maps to another database"},
        {"kind": "GBL", "name": "X(1):(5)", "database": "CODE", "reason": "global range mapping"},
        {"kind": "RTN", "name": "Y*_INT", "database": "CODE", "reason": "routine type INT"}
    ]
    do $$$AssertEquals(result.skipped.%ToJSON(), expected.%ToJSON())
}

/// When routines and globals share a database, mappings to it only restate the default.
Method TestSameRoutinesAndGlobalsDatabase()
{
    set rows = [
        {"kind": "GBL", "name": "Foo", "type": "", "database": "CODE"},
        {"kind": "GBL", "name": "Config", "type": "", "database": "CFG"}
    ]
    set result = ##class(%IPM.Lifecycle.Database.NamespaceMappings).Classify(rows, "CODE", "CODE", [])
    do $$$AssertEquals(result.copy.%Size(), 0)
    do $$$AssertEquals(result.skipped.%Size(), 1)
    do $$$AssertEquals(result.skipped.%Get(0).name, "Config")
}

}
