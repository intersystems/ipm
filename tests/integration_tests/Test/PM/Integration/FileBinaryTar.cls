/// Most convenient to represent this as an integration test
/// to reuse the integration test packages.
Class Test.PM.Integration.FileBinaryTar Extends %UnitTest.TestCase
{

Method TestPackageAndExtract()
{
  set sc = $$$OK
  try {
    set tTestRoot = ##class(%File).NormalizeDirectory($get(^UnitTestRoot))

    set tModuleDir = ##class(%File).NormalizeDirectory(##class(%File).GetDirectory(tTestRoot)_"/_data/simple-module/")
    set sc = ##class(%IPM.Main).Shell("load -build "_tModuleDir)
    do $$$AssertStatusOK(sc,"Loaded SimpleModule module successfully.")

    set tempDir = ##class(%Library.File).TempFilename()_"dir"
    set sc = ##class(%IPM.Main).Shell("simplemodule package -only -DPath="_tempDir)
    do $$$AssertStatusOK(sc,"Packaged SimpleModule successfully.")

    set outFile = ##class(%Library.File).TempFilename()
    set outDir = ##class(%Library.File).NormalizeDirectory(##class(%Library.File).TempFilename()_"dir-out")
    do ##class(%Library.File).CreateDirectoryChain(outDir)
    do $$$AssertEquals($zf(-100,"/STDOUT="""_outFile_"""/STDERR="""_outFile_"""","tar","-xvf",tempDir_".tgz","-C",outDir),0)

    do $$$AssertNotTrue(##class(%File).DirectoryExists(outDir_"src/cls/Test/Test"))
    do $$$AssertNotTrue(##class(%File).DirectoryExists(outDir_"src/src"))
    do $$$AssertNotTrue(##class(%File).DirectoryExists(outDir_"simplemodule"))
    do $$$AssertTrue(##class(%File).Exists(outDir_"src/cls/Test/Test.cls"))
    do $$$AssertTrue(##class(%File).Exists(outDir_"module.xml"))

    set sc = ##class(%IPM.Main).Shell("load "_tempDir_".tgz")
    do $$$AssertStatusOK(sc,"Loaded SimpleModule module successfully from .tgz file.")

    set sc = ##class(%IPM.Main).Shell("load "_outDir)
    do $$$AssertStatusOK(sc,"Loaded SimpleModule module successfully from package directory.")
  } catch e {
    do $$$AssertStatusOK(e.AsStatus(),"An exception occurred.")
  }
}

Method TestLoadDestinationDirectory()
{
  set sc = $$$OK
  try {
    set tTestRoot = ##class(%File).NormalizeDirectory($get(^UnitTestRoot))
    set tModuleDir = ##class(%File).NormalizeDirectory(##class(%File).GetDirectory(tTestRoot)_"/_data/simple-module/")

    // Load from directory — module stays in-place, Root points to the source directory.
    set sc = ##class(%IPM.Main).Shell("load "_tModuleDir)
    do $$$AssertStatusOK(sc,"Loaded SimpleModule from directory.")
    set tModule = ##class(%IPM.Storage.Module).NameOpen("simplemodule",,.sc)
    do $$$AssertStatusOK(sc,"Opened module after directory load.")
    do $$$AssertEquals(tModule.Root, tModuleDir, "Module Root points to source directory after load from directory.")
    set sc = ##class(%IPM.Main).Shell("uninstall simplemodule")
    do $$$AssertStatusOK(sc,"Uninstalled SimpleModule.")

    // Load from tarball — files should land in <ModuleRoot>/<name>/<version>/
    set tempDir = ##class(%Library.File).TempFilename()_"dir"
    set sc = ##class(%IPM.Main).Shell("load -build "_tModuleDir)
    do $$$AssertStatusOK(sc,"Loaded SimpleModule from directory to enable packaging.")
    set sc = ##class(%IPM.Main).Shell("simplemodule package -only -DPath="_tempDir)
    do $$$AssertStatusOK(sc,"Packaged SimpleModule.")
    set sc = ##class(%IPM.Main).Shell("uninstall simplemodule")
    do $$$AssertStatusOK(sc,"Uninstalled SimpleModule before tarball load.")
    set sc = ##class(%IPM.Main).Shell("load "_tempDir_".tgz")
    do $$$AssertStatusOK(sc,"Loaded SimpleModule from tarball.")
    set tModule = ##class(%IPM.Storage.Module).NameOpen("simplemodule",,.sc)
    do $$$AssertStatusOK(sc,"Opened module after tarball load.")
    set tExpectedDir = ##class(%Library.File).NormalizeDirectory(
      ##class(%IPM.Repo.UniversalSettings).GetModuleRoot()_tModule.Name_"/"_tModule.VersionString)
    do $$$AssertTrue(##class(%File).DirectoryExists(tExpectedDir),"Module directory exists at standard path after load from tarball.")
    do $$$AssertEquals(tModule.Root, tExpectedDir, "Module Root points to module root path after load from tarball.")
    set sc = ##class(%IPM.Main).Shell("uninstall simplemodule")
    do $$$AssertStatusOK(sc,"Uninstalled SimpleModule.")

    // Load -dev from directory — module stays in-place, Root points to the source directory.
    set sc = ##class(%IPM.Main).Shell("load -dev "_tModuleDir)
    do $$$AssertStatusOK(sc,"Loaded SimpleModule in dev mode.")
    set tModule = ##class(%IPM.Storage.Module).NameOpen("simplemodule",,.sc)
    do $$$AssertStatusOK(sc,"Opened module after dev mode load.")
    do $$$AssertEquals(tModule.Root, tModuleDir, "Module Root points to source directory in dev mode.")
    set sc = ##class(%IPM.Main).Shell("uninstall simplemodule")
    do $$$AssertStatusOK(sc,"Uninstalled SimpleModule.")
  } catch e {
    do $$$AssertStatusOK(e.AsStatus(),"An exception occurred.")
  }
}

Method TestZeroByteFilePreservedAfterExtract()
{
  set sc = $$$OK
  try {
    set testRoot = ##class(%Library.File).NormalizeDirectory($get(^UnitTestRoot))
    set moduleDir = ##class(%Library.File).NormalizeDirectory(##class(%Library.File).GetDirectory(testRoot)_"/_data/zero-byte-file")

    set sc = ##class(%IPM.Main).Shell("load -build " _ moduleDir)
    do $$$AssertStatusOK(sc,"Loaded zero-byte-file successfully.")

    set tempDir = ##class(%Library.File).ManagerDirectory()_"zero-byte-pkg-"_$job
    set sc = ##class(%IPM.Main).Shell("zero-byte-file package -only -DPath="_tempDir)
    do $$$AssertStatusOK(sc,"Packaged zero-byte-file successfully.")

    set outDir = ##class(%Library.File).NormalizeDirectory(##class(%Library.File).ManagerDirectory()_"zero-byte-out-"_$job)
    do ##class(%Library.File).CreateDirectoryChain(outDir)
    set sc = ##class(%IPM.General.Archive).Extract(tempDir_".tgz", outDir)
    do $$$AssertStatusOK(sc,"Extracted archive successfully.")

    do $$$AssertTrue(##class(%Library.File).Exists(outDir_"src/empty.txt"), "0-byte file exists after extraction.")
    do $$$AssertEquals(##class(%Library.File).GetFileSize(outDir_"src/empty.txt"), 0, "0-byte file has size 0 after extraction.")
    do $$$AssertTrue(##class(%Library.File).Exists(outDir_"src/nonempty.txt"), "Non-empty file exists after extraction.")

    // Also verify the file survives a full publish/uninstall/reinstall round-trip through an ORAS registry
    set fileCopyTarget = ##class(%Library.File).ManagerDirectory()_"../zero-byte-file/"

    set sc = ##class(%IPM.Main).Shell("repo -o -name oras -url http://oras:5000 -publish 1")
    do $$$AssertStatusOK(sc,"Set up oras repo successfully.")

    set sc = ##class(%IPM.Main).Shell("publish zero-byte-file -r oras -verbose")
    do $$$AssertStatusOK(sc,"Published zero-byte-file to ORAS successfully.")

    set sc = ##class(%IPM.Main).Shell("uninstall zero-byte-file")
    do $$$AssertStatusOK(sc,"Uninstalled zero-byte-file successfully.")
    do $$$AssertNotTrue(##class(%Library.File).Exists(fileCopyTarget_"empty.txt"), "FileCopy target cleaned on uninstall.")

    set sc = ##class(%IPM.Main).Shell("install zero-byte-file")
    do $$$AssertStatusOK(sc,"Installed zero-byte-file from ORAS successfully.")

    do $$$AssertTrue(##class(%Library.File).Exists(fileCopyTarget_"empty.txt"), "0-byte file exists after ORAS reinstall.")
    do $$$AssertEquals(##class(%Library.File).GetFileSize(fileCopyTarget_"empty.txt"), 0, "0-byte file has size 0 after ORAS reinstall.")
    do $$$AssertTrue(##class(%Library.File).Exists(fileCopyTarget_"nonempty.txt"), "Non-empty file exists after ORAS reinstall.")

    // Cleanup
    set sc = ##class(%IPM.Main).Shell("unpublish oras/zero-byte-file all -force")
    do $$$AssertStatusOK(sc,"Unpublished zero-byte-file successfully.")
    set sc = ##class(%IPM.Main).Shell("uninstall zero-byte-file")
    do $$$AssertStatusOK(sc,"Uninstalled zero-byte-file after reinstall.")
    set sc = ##class(%IPM.Main).Shell("repo -delete-all")
    do $$$AssertStatusOK(sc,"Deleted repos successfully.")
  } catch e {
    do $$$AssertStatusOK(e.AsStatus(),"An exception occurred.")
  }
}

/// macOS and Windows tar (bsdtar) and GNU tar with <code>--format=pax</code> write a pax extended header before entries.
/// The header can carry the entry's full path when it exceeds the 100-character ustar name field.
Method TestLoadPaxTarball()
{
    set workDir = ##class(%Library.File).NormalizeDirectory(##class(%Library.File).ManagerDirectory()_"pax-src-"_$job)
    set archive = ##class(%Library.File).ManagerDirectory()_"pax-"_$job_".tgz"
    try {
        set testRoot = ##class(%Library.File).NormalizeDirectory($get(^UnitTestRoot))
        set moduleDir = ##class(%Library.File).NormalizeDirectory(##class(%Library.File).GetDirectory(testRoot)_"/_data/simple-module/")
        $$$ThrowOnError(##class(%IPM.Utils.File).CopyDir(moduleDir, workDir))

        set longName = $translate($justify("", 60), " ", "a")_"/"_$translate($justify("", 60), " ", "b")_".txt"
        $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(##class(%Library.File).GetDirectory(workDir_longName)))
        set stream = ##class(%Stream.FileCharacter).%New()
        $$$ThrowOnError(stream.LinkToFile(workDir_longName))
        do stream.Write("long")
        $$$ThrowOnError(stream.%Save())

        do $$$AssertEquals($zf(-100, "", "tar", "--format=pax", "-czf", archive, "-C", workDir, "."), 0, "Created pax tarball.")

        set sc = ##class(%IPM.Main).Shell("load "_archive)
        do $$$AssertStatusOK(sc, "Loaded SimpleModule from pax tarball.")
        set module = ##class(%IPM.Storage.Module).NameOpen("simplemodule", , .sc)
        $$$ThrowOnError(sc)
        do $$$AssertTrue(##class(%Library.File).Exists(module.Root_longName), "Pax path record gives the full long file name.")
        do $$$AssertNotTrue(##class(%Library.File).Exists(module.Root_"PaxHeaders"), "Pax headers are not extracted as files.")
    } catch e {
        do $$$AssertStatusOK(e.AsStatus(), "An exception occurred.")
    }
    do ##class(%IPM.Main).Shell("uninstall simplemodule")
    do ##class(%IPM.Utils.File).RemoveDirectoryTree(workDir)
    do ##class(%Library.File).Delete(archive)
}

Method TestLoadTarballFailureRemovesTempDirectory()
{
    set workDir = ##class(%Library.File).NormalizeDirectory(##class(%Library.File).ManagerDirectory()_"no-module-src-"_$job)
    set archive = ##class(%Library.File).ManagerDirectory()_"no-module-"_$job_".tgz"
    try {
        $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(workDir))
        set stream = ##class(%Stream.FileCharacter).%New()
        $$$ThrowOnError(stream.LinkToFile(workDir_"readme.txt"))
        do stream.Write("not a module")
        $$$ThrowOnError(stream.%Save())
        do $$$AssertEquals($zf(-100, "", "tar", "-czf", archive, "-C", workDir, "."), 0, "Created tarball without module.xml.")

        set before = ..ListTempDirectories()
        set sc = ##class(%IPM.Main).Shell("load "_archive)
        do $$$AssertStatusNotOK(sc, "Load fails without module.xml.")
        do $$$AssertEquals(..ListTempDirectories(), before, "Failed load leaves no extraction directory behind.")
    } catch e {
        do $$$AssertStatusOK(e.AsStatus(), "An exception occurred.")
    }
    do ##class(%IPM.Utils.File).RemoveDirectoryTree(workDir)
    do ##class(%Library.File).Delete(archive)
}

/// Returns the subdirectories of the IRIS temp directory as a sorted, comma-delimited string.
ClassMethod ListTempDirectories() As %String
{
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT Name FROM %Library.File_FileSet(?, ?, ?, ?) WHERE Type = 'D'", ##class(%SYS.System).TempDirectory(), "*", "Name", 1)
    $$$ThrowSQLIfError(rs.%SQLCODE, rs.%Message)
    set list = ""
    while rs.%Next(.sc) {
        $$$ThrowOnError(sc)
        set list = list_","_rs.%Get("Name")
    }
    $$$ThrowOnError(sc)
    return list
}

}
