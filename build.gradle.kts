allprojects {
    group = property("group") as String
    version = property("version") as String
}

// Paper API brings Guava onto plugin compile classpaths (and onto the test
// classpaths of plugins that redeclare it as testImplementation). The resolved
// version is transitive, so Dependabot cannot bump it. Require the patched
// release on every configuration that extends implementation, which covers
// compileClasspath, testCompileClasspath, and testRuntimeClasspath.
subprojects {
    plugins.withId("java") {
        val pluginProject = this@subprojects
        pluginProject.dependencies {
            constraints {
                add("implementation", pluginProject.libs.guava.get()) {
                    because("GHSA-xxph-c9ww-hj94")
                }
            }
        }
    }
}
