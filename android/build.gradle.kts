// The AppGallery Connect plugin (Huawei Push, settings.gradle.kts) reads the
// Android Gradle Plugin version from the root buildscript classpath and fails
// without it. Same version as in settings.gradle.kts.
buildscript {
    repositories {
        google()
        mavenCentral()
    }
    dependencies {
        classpath("com.android.tools.build:gradle:8.11.1")
    }
}

allprojects {
    repositories {
        google()
        mavenCentral()
        // Huawei Push SDK (huawei_push).
        maven { url = uri("https://developer.huawei.com/repo/") }
    }
    // livekit_client 2.3.x uses com.github.paramsen:noise, whose libnoise.so is
    // built for 4 KB pages; Google Play rejects apps without 16 KB page support.
    // LiveKit's own fork (same classes, 16 KB aligned) replaced it in 2.5.0+hotfix.1.
    configurations.all {
        resolutionStrategy.dependencySubstitution {
            substitute(module("com.github.paramsen:noise"))
                .using(module("io.livekit:noise:2.0.0"))
        }
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
