group = "com.devsolux.cyanbridge"
version = "1.0.0"

buildscript {
    repositories {
        google()
        mavenCentral()
    }
    dependencies {
        classpath("com.android.tools.build:gradle:9.3.1")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:2.4.20")
    }
}

plugins {
    id("com.android.library")
}

android {
    namespace = "com.devsolux.cyanbridge"
    compileSdk = 36

    defaultConfig {
        minSdk = 24
        consumerProguardFiles("consumer-rules.pro")
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    testOptions {
        unitTests.isReturnDefaultValues = true
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

repositories {
    google()
    mavenCentral()
    maven { url = uri("$projectDir/vendor") }
}

dependencies {
    implementation("com.devsolux.vendor:heycyan:20250723.1")
    implementation("androidx.core:core:1.15.0")
    implementation("androidx.localbroadcastmanager:localbroadcastmanager:1.1.0")
    implementation("androidx.media3:media3-exoplayer:1.11.1")
    implementation("androidx.media3:media3-exoplayer-rtsp:1.11.1")
    testImplementation("org.json:json:20250517")
    testImplementation("junit:junit:4.13.2")
}

// A consuming app resolves transitive artifacts using its own repositories.
// Limit this local repository to the exact bundled vendor artifact.
val cyanBridgeVendorRepository = layout.projectDirectory.dir("vendor").asFile
rootProject.allprojects {
    repositories {
        exclusiveContent {
            forRepository {
                maven {
                    name = "CyanBridgeVendor"
                    url = uri(cyanBridgeVendorRepository)
                }
            }
            filter { includeModule("com.devsolux.vendor", "heycyan") }
        }
    }
}
