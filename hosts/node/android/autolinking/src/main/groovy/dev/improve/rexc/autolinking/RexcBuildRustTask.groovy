package dev.improve.rexc.autolinking

import org.gradle.api.DefaultTask
import org.gradle.api.file.ConfigurableFileCollection
import org.gradle.api.file.DirectoryProperty
import org.gradle.api.provider.Property
import org.gradle.api.tasks.Input
import org.gradle.api.tasks.InputFiles
import org.gradle.api.tasks.Internal
import org.gradle.api.tasks.OutputDirectory
import org.gradle.api.tasks.PathSensitive
import org.gradle.api.tasks.PathSensitivity
import org.gradle.api.tasks.TaskAction
import org.gradle.process.ExecOperations

import javax.inject.Inject

abstract class RexcBuildRustTask extends DefaultTask {
  @Input
  abstract Property<String> getNodeExecutable()

  @Input
  abstract Property<String> getCliPath()

  @Input
  abstract Property<String> getProjectRoot()

  @Input
  abstract Property<String> getAbis()

  @Internal
  abstract DirectoryProperty getNdkDirectory()

  @Input
  abstract Property<Integer> getMinSdk()

  @Input
  abstract Property<String> getProfile()

  @Input
  abstract Property<String> getTestModule()

  @InputFiles
  @PathSensitive(PathSensitivity.RELATIVE)
  abstract ConfigurableFileCollection getCrateSources()

  @OutputDirectory
  abstract DirectoryProperty getOutputDirectory()

  @Inject
  protected abstract ExecOperations getExecOperations()

  @TaskAction
  void build() {
    List<String> args = [
      nodeExecutable.get(),
      cliPath.get(),
      "rust",
      "build",
      "--platform", "android",
      "--project", projectRoot.get(),
      "--abis", abis.get(),
      "--ndk", ndkDirectory.get().asFile.absolutePath,
      "--min-sdk", minSdk.get().toString(),
      "--profile", profile.get(),
      "--out", outputDirectory.get().asFile.absolutePath,
    ]
    String mod = testModule.getOrElse("")
    if (!mod.isEmpty()) {
      args.addAll(["--module", mod])
    }
    execOperations.exec { spec ->
      spec.workingDir(new File(projectRoot.get()))
      spec.commandLine(args)
    }
  }
}
