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
    project.evaluationDependsOn(":app")
}

subprojects {
    // 修复 file_picker 11.x 在 AGP 9 + android.builtInKotlin=false 下 Kotlin 无人编译的问题：
    // 它在 AGP>=9 时跳过自apply KGP（期望 AGP 内建 Kotlin），而 Flutter 模板关闭了内建 Kotlin，
    // 导致 FilePickerPlugin.kt 不被编译、GeneratedPluginRegistrant 找不到 FilePickerPlugin 类。
    // 这里给「带 com.android.library 但没有 Kotlin 插件」的子项目补发 KGP（与 :app 相同的 2.4.20）。
    plugins.withId("com.android.library") {
        if (!plugins.hasPlugin("org.jetbrains.kotlin.android")) {
            apply(plugin = "org.jetbrains.kotlin.android")
            extensions.configure<org.jetbrains.kotlin.gradle.dsl.KotlinAndroidProjectExtension> {
                compilerOptions.jvmTarget.set(
                    org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17,
                )
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
