import java.nio.channels.FileChannel
import java.nio.channels.FileLock
import java.nio.channels.OverlappingFileLockException
import java.nio.file.StandardOpenOption
import java.util.concurrent.TimeUnit
import org.gradle.api.file.RegularFileProperty
import org.gradle.api.provider.Property
import org.gradle.api.services.BuildService
import org.gradle.api.services.BuildServiceParameters

pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.5.0" apply false
    id("org.jetbrains.kotlin.android") version "2.4.21" apply false
}

include(":app")

// Cover direct Gradle/Flutter commands as well as the personal build script.
// Competing checkouts otherwise consume the warm daemon and compile in parallel.
abstract class HermesBuildLease : BuildService<HermesBuildLease.Parameters>, AutoCloseable {
    interface Parameters : BuildServiceParameters {
        val lockFile: RegularFileProperty
        val waitSeconds: Property<Long>
    }

    private var channel: FileChannel? = null
    private var lease: FileLock? = null

    @Synchronized
    fun acquire() {
        if (lease != null) return
        val lockPath = parameters.lockFile.get().asFile.toPath()
        val maxWaitSeconds = parameters.waitSeconds.getOrElse(120L).coerceAtLeast(0L)
        val opened = FileChannel.open(
            lockPath,
            StandardOpenOption.CREATE, StandardOpenOption.WRITE
        )
        try {
            fun tryAcquire(): FileLock? =
                try { opened.tryLock() } catch (_: OverlappingFileLockException) { null }

            var acquired = tryAcquire()
            if (acquired == null && maxWaitSeconds > 0L) {
                println(
                    "Another Wing build is running; waiting up to ${maxWaitSeconds}s " +
                        "for ${lockPath.fileName}..."
                )
                val startedNanos = System.nanoTime()
                val deadlineNanos = startedNanos + TimeUnit.SECONDS.toNanos(maxWaitSeconds)
                while (acquired == null) {
                    val remainingNanos = deadlineNanos - System.nanoTime()
                    if (remainingNanos <= 0L) break
                    val sleepMs = minOf(500L, TimeUnit.NANOSECONDS.toMillis(remainingNanos).coerceAtLeast(1L))
                    Thread.sleep(sleepMs)
                    acquired = tryAcquire()
                }
                if (acquired != null) {
                    val waitedSeconds = TimeUnit.NANOSECONDS.toSeconds(System.nanoTime() - startedNanos)
                    println("Acquired ${lockPath.fileName} after ${waitedSeconds}s; continuing Wing build.")
                }
            }
            check(acquired != null) {
                "Another Wing build is running. Let it finish, then retry. " +
                    "Reuse one checkout to keep Flutter and Gradle incremental outputs."
            }
            channel = opened
            lease = acquired
        } catch (failure: Throwable) {
            if (failure is InterruptedException) {
                Thread.currentThread().interrupt()
            }
            opened.close()
            throw failure
        }
    }

    override fun close() {
        try { lease?.release() } finally { channel?.close() }
    }
}

val buildLockWaitSeconds = providers.gradleProperty("wingBuildLockWaitSeconds")
    .orElse(providers.environmentVariable("WING_BUILD_LOCK_WAIT_SECONDS"))
    .orNull
    ?.trim()
    ?.takeIf { it.isNotEmpty() }
    ?.let { raw ->
        raw.toLongOrNull()?.takeIf { it >= 0L }
            ?: throw IllegalArgumentException(
                "wingBuildLockWaitSeconds / WING_BUILD_LOCK_WAIT_SECONDS must be a non-negative integer, got '$raw'."
            )
    }
    ?: 120L

val hermesBuildLease = gradle.sharedServices.registerIfAbsent("hermesBuildLease", HermesBuildLease::class) {
    parameters.lockFile.fileValue(gradle.gradleUserHomeDir.resolve("wing-build.lock"))
    parameters.waitSeconds.set(buildLockWaitSeconds)
}
hermesBuildLease.get().acquire()
gradle.beforeProject {
    tasks.configureEach { usesService(hermesBuildLease) }
}
