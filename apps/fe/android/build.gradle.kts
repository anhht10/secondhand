allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    if (name == "tflite_flutter") {
        tasks.matching { it.javaClass.name.contains("KotlinCompile") }.configureEach {
            val options = javaClass.getMethod("getCompilerOptions").invoke(this)
            val jvmTargetProp = options.javaClass.getMethod("getJvmTarget").invoke(options)
            val jvmTargetClass = Class.forName(
                "org.jetbrains.kotlin.gradle.dsl.JvmTarget",
                true,
                javaClass.classLoader,
            )
            val jvm11 = jvmTargetClass.getMethod("fromTarget", String::class.java).invoke(null, "11")
            jvmTargetProp.javaClass.getMethod("set", Any::class.java).invoke(jvmTargetProp, jvm11)
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
