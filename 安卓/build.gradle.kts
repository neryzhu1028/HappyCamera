plugins {
    id("com.android.application") version "8.7.3" apply false
    id("org.jetbrains.kotlin.android") version "2.0.21" apply false
    id("org.jetbrains.kotlin.plugin.compose") version "2.0.21" apply false
    id("org.jetbrains.kotlin.plugin.serialization") version "2.0.21" apply false
}

// On macOS external exFAT drives (/Volumes/...), keep Gradle build dirs on internal SSD for speed and clean builds.
if (rootDir.absolutePath.startsWith("/Volumes/")) {
    allprojects {
        layout.buildDirectory.set(file("/tmp/lepai-android-build/${project.name}"))
    }
}
