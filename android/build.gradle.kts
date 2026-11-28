allprojects {
    repositories {
        google()
        mavenCentral()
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

// Some TV plugins pin an old compileSdk (android_tv_text_field: 33), which current
// androidx dependencies reject in checkAarMetadata. compileSdk only selects the API
// level a library compiles against; it does not change its minSdk or runtime
// behaviour, so raising it for library modules is safe.
subprojects {
    fun raiseCompileSdk() {
        val android = extensions.findByName("android") as? com.android.build.gradle.LibraryExtension ?: return
        if ((android.compileSdk ?: 0) < 36) android.compileSdk = 36
    }
    // Must run after the plugin's own `android { compileSdkVersion 33 }` block.
    if (state.executed) raiseCompileSdk() else afterEvaluate { raiseCompileSdk() }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
