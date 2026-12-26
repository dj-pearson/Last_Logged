import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("com.google.dagger.hilt.android")
    id("com.google.devtools.ksp")
    id("org.jetbrains.kotlin.plugin.serialization")
    id("org.jetbrains.kotlin.plugin.compose")
    id("io.github.takahirom.roborazzi")
    // Writes res/raw/aboutlibraries.json for the licenses screen from what the build really contains.
    id("com.mikepenz.aboutlibraries.plugin")
}

// Apply the Google Services plugin only when a real google-services.json is present.
// This lets local dev and CI builds succeed without Firebase configured; FCM is wired
// end-to-end once the real file is dropped into android/app/google-services.json.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}

val localProperties = Properties().apply {
    val file = rootProject.file("local.properties")
    if (file.exists()) load(file.inputStream())
}

val keystoreProperties = Properties().apply {
    val file = rootProject.file("keystore.properties")
    if (file.exists()) load(file.inputStream())
}
val hasReleaseKeystore = keystoreProperties.getProperty("storeFile")?.isNotBlank() == true

android {
    namespace = "com.pearsonmedia.lastlogged"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.pearsonmedia.lastlogged"
        minSdk = 26
        targetSdk = 36
        // Overridden by deploy-android.yml (VERSION_CODE from the run number,
        // VERSION_NAME from the git tag). Defaults keep local builds working.
        versionCode = (System.getenv("VERSION_CODE") ?: "1").toInt()
        versionName = System.getenv("VERSION_NAME") ?: "1.0.0"

        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"

        vectorDrawables {
            useSupportLibrary = true
        }

        // Build config fields from local.properties
        buildConfigField("String", "SUPABASE_URL",
            "\"${localProperties.getProperty("SUPABASE_URL", "https://placeholder.supabase.co")}\"")
        buildConfigField("String", "SUPABASE_ANON_KEY",
            "\"${localProperties.getProperty("SUPABASE_ANON_KEY", "placeholder-key")}\"")
        // The edge service is hosted apart from Supabase. Blank turns account
        // deletion into a clear "not available" message.
        buildConfigField("String", "EDGE_FUNCTIONS_URL",
            "\"${localProperties.getProperty("EDGE_FUNCTIONS_URL", "")}\"")
        buildConfigField("String", "REVENUECAT_API_KEY",
            "\"${localProperties.getProperty("REVENUECAT_API_KEY", "placeholder-key")}\"")
        buildConfigField("String", "TELEMETRYDECK_APP_ID",
            "\"${localProperties.getProperty("TELEMETRYDECK_APP_ID", "")}\"")
        buildConfigField("String", "GOOGLE_WEB_CLIENT_ID",
            "\"${localProperties.getProperty("GOOGLE_WEB_CLIENT_ID", "")}\"")
        // Optional. Blank disables crash reporting entirely.
        buildConfigField("String", "SENTRY_DSN",
            "\"${localProperties.getProperty("SENTRY_DSN", "")}\"")

        ksp {
            arg("room.schemaLocation", "$projectDir/schemas")
        }
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                storeFile = rootProject.file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            // Unsigned without the upload key. A debug-signed release installs and looks
            // fine, then Play refuses it, or worse, somebody hands it out.
            signingConfig = if (hasReleaseKeystore) signingConfigs.getByName("release") else null
        }
        debug {
            isDebuggable = true
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlin {
        compilerOptions {
            jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
        }
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    packaging {
        resources {
            excludes += "/META-INF/{AL2.0,LGPL2.1}"
        }
    }

    // android.util.Log and friends throw in plain JVM tests unless stubbed.
    testOptions {
        unitTests.isReturnDefaultValues = true
        // Robolectric needs the merged manifest and resources.
        unitTests.isIncludeAndroidResources = true
    }

    // Room's exported schema JSON must be readable by MigrationTestHelper at
    // runtime, so expose app/schemas/ as androidTest assets.
    sourceSets {
        getByName("androidTest") {
            assets.srcDir("$projectDir/schemas")
        }
    }
}

// The unit tests run against the debug build only. The Compose tests need the empty
// activity from ui-test-manifest, which a release build must not contain, and R8 never
// touches classes under unit test, so a second run would prove nothing. The minified
// build is checked by starting it: see the smoke test in android-ci.yml.
androidComponents {
    beforeVariants(selector().withBuildType("release")) { variant ->
        variant.hostTests[com.android.build.api.variant.HostTestBuilder.UNIT_TEST_TYPE]?.enable = false
    }
}

android.lint {
    // A count next to a noun belongs in <plurals>.
    error += "PluralsCandidate"
}

// Reference images for ScreenshotTest. recordRoborazziDebug writes them and
// verifyRoborazziDebug compares; a plain test run does neither.
roborazzi {
    outputDir.set(file("src/test/screenshots"))
}

// Robolectric downloads its Android jar during the tests. Gradle fetches it instead,
// so it is cached with every other dependency and the tests run offline. The version
// belongs to the SDK named in src/test/resources/robolectric.properties.
val robolectricRuntime by configurations.creating
val robolectricJars by tasks.registering(Sync::class) {
    from(robolectricRuntime)
    into(layout.buildDirectory.dir("robolectric"))
}
tasks.withType<Test>().configureEach {
    dependsOn(robolectricJars)
    maxHeapSize = "2g"
    systemProperty("robolectric.offline", "true")
    providers.gradleProperty("screenshotScale").orNull?.let { systemProperty("screenshotScale", it) }
    systemProperty("robolectric.dependency.dir", layout.buildDirectory.dir("robolectric").get().asFile.path)
}

dependencies {
    // Compose BOM
    val composeBom = platform("androidx.compose:compose-bom:2025.12.01")
    implementation(composeBom)
    androidTestImplementation(composeBom)

    // Compose UI
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-graphics")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    debugImplementation("androidx.compose.ui:ui-tooling")
    debugImplementation("androidx.compose.ui:ui-test-manifest")

    // Activity & Lifecycle
    implementation("androidx.activity:activity-compose:1.12.4")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.9.4")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.9.4")

    // Navigation
    implementation("androidx.navigation:navigation-compose:2.9.8")

    // Hilt DI
    implementation("com.google.dagger:hilt-android:2.57.2")
    ksp("com.google.dagger:hilt-android-compiler:2.57.2")
    implementation("androidx.hilt:hilt-navigation-compose:1.3.0")

    // Glance (Widgets)
    implementation("androidx.glance:glance-appwidget:1.1.1")
    implementation("androidx.glance:glance-material3:1.1.1")

    // Room Database
    implementation("androidx.room:room-runtime:2.8.4")
    implementation("androidx.room:room-ktx:2.8.4")
    ksp("androidx.room:room-compiler:2.8.4")

    // Supabase
    implementation(platform("io.github.jan-tennert.supabase:bom:3.2.6"))
    implementation("io.github.jan-tennert.supabase:postgrest-kt")
    implementation("io.github.jan-tennert.supabase:auth-kt")

    // Ktor (Supabase HTTP engine)
    implementation("io.ktor:ktor-client-okhttp:3.3.3")

    // Kotlinx Serialization
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.13.0")

    // Security (EncryptedSharedPreferences)
    implementation("androidx.security:security-crypto:1.1.0")

    // Biometric
    implementation("androidx.biometric:biometric:1.1.0")

    // DataStore (preferences)
    implementation("androidx.datastore:datastore-preferences:1.1.7")

    // RevenueCat (subscriptions via Google Play Billing)
    implementation("com.revenuecat.purchases:purchases:9.29.1")

    // Firebase Cloud Messaging (remote push)
    implementation(platform("com.google.firebase:firebase-bom:34.18.0"))
    implementation("com.google.firebase:firebase-messaging")

    // Google Sign-In via Credential Manager
    implementation("androidx.credentials:credentials:1.5.0")
    implementation("androidx.credentials:credentials-play-services-auth:1.5.0")
    implementation("com.google.android.libraries.identity.googleid:googleid:1.1.1")

    // Coroutines
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")

    // Background sync
    implementation("androidx.work:work-runtime-ktx:2.11.2")

    // Core
    implementation("androidx.core:core-ktx:1.17.0")
    implementation("androidx.core:core-splashscreen:1.2.0")

    // Custom Tabs (Terms / Privacy links)
    implementation("androidx.browser:browser:1.9.0")

    // Crash reporting (no-op unless SENTRY_DSN is set)
    implementation("io.sentry:sentry-android:8.29.0")

    // Testing
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.11.0")
    testImplementation("io.mockk:mockk:1.14.6")
    testImplementation("androidx.room:room-testing:2.8.4")
    testImplementation("org.robolectric:robolectric:4.16")
    robolectricRuntime("org.robolectric:android-all-instrumented:15-robolectric-13954326-i7") {
        isTransitive = false
    }
    testImplementation("androidx.test:core-ktx:1.7.0")
    testImplementation("androidx.test.ext:junit:1.3.0")
    testImplementation("androidx.work:work-testing:2.11.2")
    testImplementation(composeBom)
    testImplementation("androidx.compose.ui:ui-test-junit4")
    testImplementation("com.google.android.apps.common.testing.accessibility.framework:accessibility-test-framework:4.1.1")
    testImplementation("io.github.takahirom.roborazzi:roborazzi:1.59.0")
    testImplementation("io.github.takahirom.roborazzi:roborazzi-compose:1.59.0")
    testImplementation("io.ktor:ktor-client-mock:3.3.3")
    testImplementation("app.cash.turbine:turbine:1.2.1")
    // The android.jar stub throws on every org.json call in unit tests; this
    // puts a real implementation ahead of it on the test classpath.
    testImplementation("org.json:json:20231013")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
    androidTestImplementation("androidx.test.espresso:espresso-core:3.7.0")
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    androidTestImplementation("androidx.room:room-testing:2.8.4")
    androidTestImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.11.0")
}
