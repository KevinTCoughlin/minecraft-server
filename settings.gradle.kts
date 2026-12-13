rootProject.name = "minecraft-server"

pluginManagement {
    repositories {
        gradlePluginPortal()
        mavenCentral()
    }
}

dependencyResolutionManagement {
    repositories {
        mavenCentral()
        maven("https://repo.papermc.io/repository/maven-public/")
        maven("https://repo.panda-lang.org/releases")
    }

    // Opt-in: -PpaperApi=26.4.build.62-alpha compiles the plugins against
    // another Paper API. Without the property nothing here runs, and the
    // version in gradle/libs.versions.toml is used.
    providers.gradleProperty("paperApi").orNull?.let { paperApi ->
        versionCatalogs {
            create("libs") {
                version("paper-api", paperApi)
            }
        }
    }
}

include("plugins:example-plugin")
include("plugins:blackjack-plugin")
include("plugins:fart-plugin")
include("plugins:paintball-autojoin-plugin")
include("plugins:paintball-announcer-plugin")
