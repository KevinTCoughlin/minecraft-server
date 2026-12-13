plugins {
    id("paper-plugin")
}

base {
    archivesName.set("ArenaAnnouncer")
}

dependencies {
    compileOnly(libs.paper.api)
    implementation(libs.kotlin.stdlib)

    testImplementation(libs.paper.api)
    testImplementation(libs.kotlin.test)
    testImplementation(libs.junit.jupiter)
    testRuntimeOnly(libs.junit.platform.launcher)
}

tasks.test {
    useJUnitPlatform()
}

tasks.register<JavaExec>("buildSoundPacks") {
    group = "build"
    description = "Build a Java resource pack and a Bedrock mcpack from packs/<name>/*.ogg."
    dependsOn(tasks.classes)
    classpath = sourceSets.main.get().runtimeClasspath
    mainClass.set("com.example.arenaannouncer.SoundPackBuilderMain")
    val packsDir = layout.projectDirectory.dir("packs")
    val outDir = layout.buildDirectory.dir("sound-packs")
    inputs.dir(packsDir)
    outputs.dir(outDir)
    args(packsDir.asFile.absolutePath, outDir.get().asFile.absolutePath)
}
