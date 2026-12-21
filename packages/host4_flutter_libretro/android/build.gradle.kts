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

android {
    namespace = "com.host4.libretro"
    compileSdk = 36
    ndkVersion = "29.0.14206865"

    defaultConfig {
        minSdk = 24
        ndk {
            abiFilters += "arm64-v8a"
        }
        externalNativeBuild {
            ndkBuild {
                arguments += listOf("APP_STL=c++_static", "RA_SOURCE_DIR=${retroArchSource.absolutePath}")
            }
        }
    }

    externalNativeBuild {
        ndkBuild {
            path = file("src/main/cpp/Android.mk")
        }
    }
}
