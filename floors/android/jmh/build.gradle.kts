plugins {
    kotlin("jvm") version "2.1.20"
    java
}

repositories {
    mavenCentral()
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

kotlin {
    jvmToolchain(17)
}

// Compile annotations stub first, then shared Kotlin/Java floor sources, then JMH harness.
sourceSets {
    main {
        kotlin {
            srcDirs("../stubs", "../kotlin")
            exclude("Main.kt")
        }
        java {
            srcDirs("../java", "src/main/java")
        }
    }
}

dependencies {
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-core:1.8.1")
    implementation("org.openjdk.jmh:jmh-core:1.37")
    annotationProcessor("org.openjdk.jmh:jmh-generator-annprocess:1.37")
}

tasks.withType<JavaCompile>().configureEach {
    options.compilerArgs.addAll(listOf("-nowarn"))
}

tasks.register<Jar>("jmhJar") {
    group = "benchmark"
    description = "Assembles an executable JMH fat JAR for HotSpot floor benchmarks."
    archiveBaseName.set("floors-jmh")
    duplicatesStrategy = DuplicatesStrategy.EXCLUDE
    manifest {
        attributes("Main-Class" to "org.openjdk.jmh.Main")
    }
    from(sourceSets.main.get().output)
    dependsOn(configurations.runtimeClasspath)
    from({
        configurations.runtimeClasspath.get()
            .filter { it.name.endsWith(".jar") }
            .map { zipTree(it) }
    }) {
        exclude("META-INF/*.SF", "META-INF/*.DSA", "META-INF/*.RSA")
    }
}
