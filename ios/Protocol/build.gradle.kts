// Independent build. The Android build does not resolve Kotlin/Native.
plugins { kotlin("multiplatform") version "2.2.10" }
repositories { mavenCentral() }

val root = file(providers.environmentVariable("DEV_TEMP_BASE").get())
layout.buildDirectory.set(root.resolve("build/projects/open-mobifitness/outputs/ios-protocol"))
kotlin {
    jvm()
    if (System.getProperty("os.name").startsWith("Mac")) {
        listOf(iosArm64(), iosSimulatorArm64()).forEach {
            it.binaries.framework {
                baseName = "OpenProtocol"
                isStatic = true
            }
        }
    }
    sourceSets {
        commonMain {
            kotlin.srcDir("../../core/src/main/kotlin")
            listOf("Measurement", "Protocols", "LegacyResistance", "LegacyRowing", "AlternateCalculations",
                "MobiSession", "MobiFtmsSession", "MobiProfile", "MobiDeviceDetails", "LiveTelemetry",
                "GattPlan", "AppleDecoder", "Telemetry", "AppleTelemetry", "RangeHint").forEach { kotlin.include("**/$it.kt") }
        }
        jvmTest {
            kotlin.srcDir("../../core/src/test/kotlin")
            resources.srcDir("../../core/src/test/resources")
            listOf("AppleDecoderTest", "V011CompatibilityTest", "OfficialProtocolTest",
                "OfficialRowingTest", "ConnectionProtocolTest")
                .forEach { kotlin.include("**/$it.kt") }
            dependencies { implementation("junit:junit:4.13.2") }
        }
    }
}
