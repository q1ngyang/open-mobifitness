package org.openmobifitness.app

import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.openmobifitness.app.data.saveUser
import org.openmobifitness.core.IdentityPolicy
import org.openmobifitness.core.Machine
import org.openmobifitness.core.WorkoutPolicy
import org.openmobifitness.core.UserProfile
import java.util.UUID

/** Dedicated emulator only. Legacy workout tests predate the multi-user start prompt. */
internal fun Controller.prepareRecordingFixture() {
    val instrumentation = InstrumentationRegistry.getInstrumentation()
    val permissions = buildList {
        if (android.os.Build.VERSION.SDK_INT >= 31) {
            add(android.Manifest.permission.BLUETOOTH_SCAN)
            add(android.Manifest.permission.BLUETOOTH_CONNECT)
        }
        if (android.os.Build.VERSION.SDK_INT >= 33) add(android.Manifest.permission.POST_NOTIFICATIONS)
    }
    permissions.forEach { instrumentation.uiAutomation.grantRuntimePermission(instrumentation.targetContext.packageName, it) }
    val user = UserProfile(UUID.nameUUIDFromBytes("v037-ui".toByteArray()).toString(), "QA")
    runBlocking {
        repo.saveUser(user)
        switchUser(user.id).join()
    }
    check(currentUser.value?.id == user.id)
    instrumentation.runOnMainSync { setIdentityPolicy(IdentityPolicy.REMEMBER) }
}

/** V034 used to create the same synthetic person with its own ID when run
 * first. Reuse only these known fixtures; never adopt a profile by name. */
internal suspend fun Controller.ensureLayoutUser(): String {
    fun id(seed: String) = UUID.nameUUIDFromBytes(seed.toByteArray()).toString()
    val preferred = id("v030-ui-a")
    val legacy = id("v034-ui")
    val existing = repo.users.value.firstOrNull { it.available && (it.id == preferred || it.id == legacy) }
    if (existing != null) {
        check(existing.name == "小林" && existing.weightKg == 65.0)
        return existing.id
    }
    repo.saveUser(UserProfile(preferred, "小林", weightKg = 65.0))
    return preferred
}

internal fun recordingPlan(name: String, machine: Machine = Machine.ELLIPTICAL) =
    WorkoutPolicy.templates(machine).single { it.id == "${name}_${machine.name.lowercase()}" }
