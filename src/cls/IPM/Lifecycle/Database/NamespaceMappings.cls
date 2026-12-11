/// Reads the packaging namespace's mappings and picks the ones package-database copies into the
/// packaged manifest. Only mappings to the routines database are copied: their content is in
/// IRIS.DAT, and the routines database is the only one the target can resolve, as
/// {$namespaceRoutineDB}. Mappings that code creates rather than declares, such as a % package
/// mapped at Reload or a global mapped by a compile-time generator, would otherwise be lost,
/// because a database install neither reloads nor compiles.
Class %IPM.Lifecycle.Database.NamespaceMappings
{

/// Returns one object per package, routine and global mapping defined for namespace ns itself:
/// {"kind": "PKG"|"RTN"|"GBL", "name": <Config name>, "type": <routine type, "" otherwise>, "database": <database>}.
/// %ALL mappings are not included.
ClassMethod Read(ns As %String) As %DynamicArray
{
    new $namespace
    set $namespace = "%SYS"
    set rows = []
    for kind = "PKG", "RTN", "GBL" {
        set configClass = $case(kind, "PKG": "Config.MapPackages", "RTN": "Config.MapRoutines", "GBL": "Config.MapGlobals")
        set statement = ##class(%SQL.Statement).%New()
        $$$ThrowOnError(statement.%PrepareClassQuery(configClass, "List"))
        set resultSet = statement.%Execute(ns)
        if (resultSet.%SQLCODE < 0) {
            throw ##class(%Exception.SQL).CreateFromSQLCODE(resultSet.%SQLCODE, resultSet.%Message)
        }
        while resultSet.%Next(.sc) {
            $$$ThrowOnError(sc)
            set type = $select(kind = "RTN": resultSet.%Get("Type"), 1: "")
            do rows.%Push({"kind": (kind), "name": (resultSet.%Get("Name")), "type": (type), "database": (resultSet.%Get("Database"))})
        }
        $$$ThrowOnError(sc)
    }
    quit rows
}

/// Sorts the rows Read returns. Returns {"copy": [<Mapping Name>, ...], "skipped": [{"kind", "name", "database", "reason"}, ...]}.
/// declaredNames holds the Name of each <Mapping> element the root and its dependencies declare.
/// Rows dropped silently appear in neither array: IPM's own mappings, which the target's IPM
/// creates itself, declared names, and mappings that only restate the namespace's default database.
ClassMethod Classify(
	rows As %DynamicArray,
	routinesDB As %String,
	globalsDB As %String,
	declaredNames As %DynamicArray) As %DynamicObject
{
    set declared = ""
    set iter = declaredNames.%GetIterator()
    while iter.%GetNext(, .declaredName) {
        set declared(declaredName) = ""
    }

    set copy = []
    set skipped = []
    set iter = rows.%GetIterator()
    while iter.%GetNext(, .row) {
        set mappingName = ..MappingName(row)
        continue:$piece(row.name, ".")="%IPM"
        // IPM's own globals, such as the repository definitions shared from another namespace.
        continue:(row.kind="GBL")&&($piece(row.name, ".")="IPM")
        continue:$data(declared(mappingName))
        if row.database = routinesDB {
            // Packaging from a namespace whose routines and globals share a database is unsupported.
            // Every mapping to it counts as restating the default, so its % mappings are dropped too.
            continue:routinesDB=globalsDB
            set reason = ""
            // AddGlobalMapping rewrites ":(" to an older subscript syntax, which mangles a range.
            if (row.kind = "GBL") && (row.name [ ":(") {
                set reason = "global range mapping"
            } elseif (row.kind = "RTN") && '$listfind($listbuild("", "MAC", "INC"), row.type) {
                set reason = "routine type " _ row.type
            }
            if reason = "" {
                do copy.%Push(mappingName)
            } else {
                do skipped.%Push(..SkippedRow(row, reason))
            }
        } elseif row.database '= globalsDB {
            do skipped.%Push(..SkippedRow(row, "maps to another database"))
        }
    }
    quit {"copy": (copy), "skipped": (skipped)}
}

/// The <Mapping> Name ApplyModuleMappings parses back into this mapping. Config stores a typed
/// routine mapping as <name>_<TYPE>. A trailing "." gives an empty extension, which
/// ApplyModuleMappings maps as routine type ALL.
ClassMethod MappingName(row As %DynamicObject) As %String [ Private ]
{
    if row.kind '= "RTN" {
        quit row.name _ "." _ row.kind
    }
    if row.type = "" {
        quit row.name _ "."
    }
    set suffix = "_" _ row.type
    set name = row.name
    if $extract(name, * - $length(suffix) + 1, *) = suffix {
        set name = $extract(name, 1, * - $length(suffix))
    }
    quit name _ "." _ row.type
}

ClassMethod SkippedRow(
	row As %DynamicObject,
	reason As %String) As %DynamicObject [ Private ]
{
    quit {"kind": (row.kind), "name": (row.name), "database": (row.database), "reason": (reason)}
}

}
