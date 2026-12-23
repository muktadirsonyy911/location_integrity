plugins {
    id("com.android.library")
}

group = "dev.muktadir"
version = "0.1.0"

android {
    namespace = "dev.muktadir.locationintegrity"
    compileSdk = 36

    defaultConfig {
        minSdk = 24
        consumerProguardFiles("consumer-rules.pro")
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    testOptions {
        unitTests.all {
            // The shared vectors every platform must reproduce.
            it.systemProperty(
                "vectors",
                rootProject.file("../../spec/test-vectors.json").absolutePath,
            )
            // Check-in bodies the Dart server package must accept.
            it.systemProperty(
                "androidCheckIns",
                rootProject.file("../../spec/native/android-check-ins.json").absolutePath,
            )
            it.environment("UPDATE_FIXTURES", System.getenv("UPDATE_FIXTURES") ?: "")
            it.testLogging { events("failed"); exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL }
        }
    }
}

kotlin {
    explicitApi()
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("com.google.android.play:integrity:1.4.0")

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.jetbrains.kotlin:kotlin-test-junit")
    // Real org.json for JVM unit tests (Android's copy is stubbed there).
    testImplementation("org.json:json:20250517")

    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
}
