plugins {
    id("com.android.library")
}

val retroArchSource = file("../../../third_party/retroarch")
check(retroArchSource.resolve("griffin/griffin.c").isFile) {
    "Initialize RetroArch in host4_flutter with git submodule update --init --checkout -- third_party/retroarch"
}

dependencies {
    testImplementation("junit:junit:4.13.2")
}

// When the app supplies its own core set, omit the plugin's prebuilt ARM64
// C++ runtime and let the NDK provide libc++_shared for both ABIs (MAME 2016).
val appProvidesCores = rootProject.file("../libretro_cores/android/arm64-v8a").isDirectory ||
    providers.gradleProperty("coreDelivery").isPresent

android {
    namespace = "com.host4.libretro"
    compileSdk = 36
    ndkVersion = "29.0.14206865"

    if (appProvidesCores) {
        sourceSets.getByName("main").jniLibs.setSrcDirs(emptyList<String>())
    }

    defaultConfig {
        minSdk = 24
        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a")
        }
        externalNativeBuild {
            ndkBuild {
                val stl = if (appProvidesCores) "c++_shared" else "c++_static"
                arguments += listOf("APP_STL=$stl", "RA_SOURCE_DIR=${retroArchSource.absolutePath}")
            }
        }
    }

    externalNativeBuild {
        ndkBuild {
            path = file("src/main/cpp/Android.mk")
        }
    }
}
