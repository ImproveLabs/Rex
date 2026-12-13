package dev.improve.rex.autolinking

import groovy.json.JsonSlurper
import org.gradle.api.GradleException
import org.gradle.api.Plugin
import org.gradle.api.initialization.Settings
import org.gradle.api.initialization.resolve.RepositoriesMode

class RexAutolinkingSettingsPlugin implements Plugin<Settings> {
  @Override
  void apply(Settings settings) {
    File projectRoot = findProjectRoot(settings)
    String nodeExec = resolveNode(settings)
    String cliPath = resolveCli(settings, projectRoot, nodeExec)

    def execResult = settings.providers.exec { spec ->
      spec.workingDir(projectRoot)
      spec.commandLine(nodeExec, cliPath, "autolinking", "resolve", "--platform", "android", "--project", projectRoot.absolutePath, "--json")
    }
    String stdout = execResult.standardOutput.asText.get()
    Map resolution = new JsonSlurper().parseText(stdout) as Map

    List<String> moduleDirs = []
    for (Map mod : (resolution.modules as List<Map>)) {
      Map android = mod.android as Map
      if (android == null) continue
      File dir = new File(android.project as String).canonicalFile
      moduleDirs.add(dir.absolutePath)
      String gradlePath = android.gradlePath as String
      if (settings.findProject(dir) == null && settings.findProject(gradlePath) == null) {
        settings.include(gradlePath)
        settings.project(gradlePath).projectDir = dir
      }
    }

    File linkDir = new File(resolution.rex.android.link as String).canonicalFile
    if (settings.findProject(linkDir) == null && settings.findProject(":rex-link") == null) {
      settings.include(":rex-link")
      settings.project(":rex-link").projectDir = linkDir
    }

    File mavenDir = new File(resolution.rex.android.maven as String)
    if (mavenDir.isDirectory()) {
      configureRepositories(settings, mavenDir)
    }

    String appProjectPath = settings.providers.gradleProperty("rex.android.appProject").getOrElse(":app").get()
    settings.gradle.beforeProject { project ->
      if (project.path == appProjectPath) {
        project.extensions.extraProperties.set("rexAutolinkingResolution", resolution)
        project.extensions.extraProperties.set("rexAutolinkingModuleDirs", moduleDirs)
        project.extensions.extraProperties.set("rexAutolinkingNodeExecutable", nodeExec)
        project.pluginManager.withPlugin("com.android.application") {
          project.pluginManager.apply("dev.improve.rex.autolinking.app")
        }
      }
    }
  }

  private static File findProjectRoot(Settings settings) {
    String explicit = settings.providers.gradleProperty("rex.projectRoot").orNull
    if (explicit != null) {
      return new File(explicit).canonicalFile
    }
    if (new File(settings.rootDir, "package.json").isFile()) {
      return settings.rootDir.canonicalFile
    }
    File parent = settings.rootDir.parentFile
    if (parent != null && new File(parent, "package.json").isFile()) {
      return parent.canonicalFile
    }
    throw new GradleException("Rex autolinking: no package.json in ${settings.rootDir} or its parent")
  }

  private static String resolveNode(Settings settings) {
    String envNode = System.getenv("REX_NODE")
    if (envNode != null && !envNode.isEmpty()) return envNode
    for (String candidate : ["/opt/homebrew/bin/node", "/usr/local/bin/node", "/usr/bin/node"]) {
      if (new File(candidate).canExecute()) return candidate
    }
    return "node"
  }

  private static String resolveCli(Settings settings, File projectRoot, String nodeExec) {
    String explicit = settings.providers.gradleProperty("rex.cli").orNull
    if (explicit != null) return explicit
    def result = settings.providers.exec { spec ->
      spec.workingDir(projectRoot)
      spec.commandLine(
        nodeExec,
        "--print",
        "const path=require('path'); const pkgPath=require.resolve('@improvelabs/rex/package.json'); const pkg=require(pkgPath); path.join(path.dirname(pkgPath), (pkg.bin && pkg.bin.rex) || 'bin/rex.js')",
      )
    }
    return result.standardOutput.asText.get().trim()
  }

  private static void configureRepositories(Settings settings, File mavenDir) {
    URI mavenUri = mavenDir.toURI()
    def mode = settings.dependencyResolutionManagement.repositoriesMode.get()
    if (mode != RepositoriesMode.PREFER_PROJECT) {
      settings.dependencyResolutionManagement.repositories.maven { repo ->
        repo.url = mavenUri
      }
    }
    if (mode != RepositoriesMode.FAIL_ON_PROJECT_REPOS) {
      settings.gradle.beforeProject { project ->
        project.repositories.maven { repo ->
          repo.url = mavenUri
        }
      }
    }

    String gradlePluginVersion = findPublishedVersion(new File(mavenDir, "dev/improve/rex/expo-modules-v2-gradle-plugin"))
    settings.gradle.beforeRootProject { rootProject ->
      rootProject.buildscript.repositories.maven { repo ->
        repo.url = mavenUri
      }
      if (gradlePluginVersion != null) {
        rootProject.buildscript.dependencies.add("classpath", "dev.improve.rex:expo-modules-v2-gradle-plugin:${gradlePluginVersion}")
      }
    }
  }

  private static String findPublishedVersion(File artifactDir) {
    if (!artifactDir.isDirectory()) return null
    File[] dirs = artifactDir.listFiles({ File f -> f.isDirectory() } as FileFilter)
    if (dirs == null || dirs.length == 0) return null
    return dirs.collect { it.name }.sort().last()
  }
}
