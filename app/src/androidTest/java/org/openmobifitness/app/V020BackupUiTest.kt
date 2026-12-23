package org.openmobifitness.app

import android.graphics.Bitmap
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.*
import org.junit.Assert.*
import org.openmobifitness.app.data.TransferPhase
import org.openmobifitness.core.LEGACY_USER_ID
import org.openmobifitness.core.UserProfile
import org.openmobifitness.app.data.saveUser
import org.openmobifitness.core.Machine
import org.openmobifitness.core.MetricId
import java.io.File

/** Explicit large_backup argument enables the real system document-picker path. */
class V020BackupUiTest {
    @get:Rule val compose=createAndroidComposeRule<MainActivity>()
    @Test fun largeArchiveFromTheSystemPickerRestoresSelectedPreferences() {
        val instrumentation=InstrumentationRegistry.getInstrumentation()
        val requested=InstrumentationRegistry.getArguments().getString("large_backup")
        Assume.assumeTrue("Supply a fixture in Downloads and pass large_backup",requested!=null)
        val filename=requireNotNull(requested)
        val c=(compose.activity.application as OpenMobiApp).controller
        val readingTitle=compose.activity.getString(R.string.backup_reading)
        val device=UiDevice.getInstance(instrumentation)
        Configurator.getInstance().waitForIdleTimeout=100
        val dir=File(compose.activity.getExternalFilesDir(null),"v020-large-backup-ui").apply { mkdirs() }
        fun shot(name: String, waitForIdle: Boolean = true) {
            if (waitForIdle) compose.waitForIdle()
            Thread.sleep(500)
            val bitmap=instrumentation.uiAutomation.takeScreenshot() ?: error("Screenshot unavailable")
            File(dir,"$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG,100,it) }; bitmap.recycle()
        }
        compose.waitUntil(30000) { c.state.value.ready }
        val activeUser=UserProfile(java.util.UUID.nameUUIDFromBytes("v037-backup".toByteArray()).toString(),"QA Backup")
        runBlocking {
            c.repo.saveUser(activeUser)
            c.switchUser(activeUser.id).join()
        }
        val previousTarget=c.display.targetCadence.value
        compose.runOnUiThread {
            c.dismissResult(); c.exitControl(); c.setTheme("light"); c.setImperial(false)
            compose.activity.page.value=3; compose.activity.settingsSection.value="data"
        }
        val before=runBlocking(Dispatchers.IO) { c.repo.db.records().sampleCount() }
        val metricSelection=listOf(MetricId.HEART,MetricId.CADENCE)
        compose.runOnUiThread { c.display.save(DisplayScope.TRAINING,metricSelection,Machine.ELLIPTICAL) }
        var imported: String?=null
        try {
            compose.onNodeWithTag("import-backup").performScrollTo().performClick()
            if(!device.wait(Until.hasObject(By.text(filename)),3000)) {
                val roots=device.wait(Until.findObject(By.desc("Show roots")),20000)
                assertNotNull("System document picker must finish opening",roots)
                roots!!.click()
                // Android 10 retains the old directory and its accessibility
                // nodes behind the drawer. Wait for the actual root selector,
                // then for it to disappear before obtaining a fresh file node.
                val chooser=By.text("Open from")
                assertTrue("Directory drawer must open",device.wait(Until.hasObject(chooser),15000))
                // The provider populates the rows after the drawer title.
                // Exclude the breadcrumb and the toolbar behind the drawer.
                val downloads=device.findObject(UiSelector().resourceId("android:id/title").text("Downloads"))
                assertTrue("Downloads root must be available",downloads.waitForExists(20000))
                device.waitForIdle(2000)
                shot("00-downloads-root")
                assertTrue("Downloads must accept the tap",downloads.click())
                assertTrue("Directory drawer must close",device.wait(Until.gone(chooser),15000))
                device.waitForIdle(2000)
            }
            assertTrue("Large fixture must be selectable in the system picker",
                device.wait(Until.hasObject(By.text(filename)),20000))
            shot("01-system-picker")
            device.wait(Until.findObject(By.text(filename)),10000)!!.click()
            // Let the Compose test clock draw the dialog while DocumentsUI
            // animates out. UiAutomator alone does not advance this clock.
            compose.waitUntil(120000) {
                c.backup.status.value?.phase==TransferPhase.READING &&
                    device.hasObject(By.text(readingTitle))
            }
            shot("02-reading", waitForIdle = false)
            // Wait on the transfer itself. Advancing Compose frames for every
            // poll competes with staging 360001 samples on software emulators.
            val terminal=setOf(TransferPhase.COMPLETE,TransferPhase.CANCELLED,TransferPhase.FAILED)
            val transferTimeout=30 * 60 * 1000L
            runBlocking {
                withTimeout(transferTimeout) {
                    c.backup.preview.combine(c.backup.status) { staged,status ->
                        staged!=null || status?.phase in terminal
                    }.first { it }
                }
            }
            val preview=c.backup.preview.value
            assertNotNull("Archive must reach a valid preview: ${c.backup.status.value}",preview)
            assertEquals(360001L,preview!!.preview.samples)
            imported=runBlocking(Dispatchers.IO) { preview.db.records().sessions().single().id }
            compose.onNodeWithTag("confirm-restore").assertIsDisplayed()
            shot("03-preview")
            compose.onAllNodesWithText(compose.activity.getString(R.string.backup_appearance)).onLast().performScrollTo().performClick()
            compose.onNodeWithTag("confirm-restore").performClick()
            runBlocking {
                withTimeout(transferTimeout) {
                    c.backup.status.first { it?.phase in terminal }
                }
            }
            assertEquals(TransferPhase.COMPLETE,c.backup.status.value?.phase)
            assertEquals(before+360001,runBlocking(Dispatchers.IO) { c.repo.db.records().sampleCount() })
            // v1 personal preferences migrate to the legacy owner. The active user must not change.
            val legacy=c.repo.profilePreferences.forUser(LEGACY_USER_ID)
            assertEquals("dark",legacy.getString("theme",null))
            assertTrue(legacy.getBoolean("imperial",false))
            val hints=runBlocking(Dispatchers.IO) { c.repo.db.records().user(LEGACY_USER_ID).legacyHints }
            assertEquals(27,org.json.JSONObject(hints).getInt("target_cadence"))
            assertEquals(activeUser.id,c.currentUser.value?.id)
            assertEquals("light",c.theme.value)
            assertFalse(c.imperial.value)
            assertEquals(previousTarget,c.display.targetCadence.value)
            assertEquals("Unselected metric preferences must stay unchanged",metricSelection,c.display.selected(DisplayScope.TRAINING,Machine.ELLIPTICAL))
            compose.waitForIdle()
            shot("04-restored-preferences")
            // A single subsequent CSV import must be independent of the 360001 stored samples.
            val small=org.openmobifitness.core.Session(elapsedMs=2000,status="completed",demo=true)
            val point=org.openmobifitness.core.Sample(small.id,1000,org.openmobifitness.core.Metrics(resistance=0.0))
            runBlocking {
                assertEquals(1,c.repo.importArchive(org.openmobifitness.core.Archive(sessions=listOf(small))))
                try {
                    val incoming=org.openmobifitness.core.Archive(samples=listOf(point))
                    assertEquals(1,c.repo.importArchive(incoming))
                    assertEquals(0,c.repo.importArchive(incoming))
                    assertEquals(listOf(point),c.repo.archive(small.id).samples)
                } finally { c.repo.deleteSession(small.id) }
            }
            assertEquals(before+360001,runBlocking(Dispatchers.IO) { c.repo.db.records().sampleCount() })
            File(dir,"result.txt").writeText("system_picker=true\nsamples_restored=360001\npreferences=appearance only\nresult=passed\n")
        } finally {
            compose.runOnUiThread { c.backup.cancel(); c.backup.discard(); c.backup.dismiss() }
            imported?.let { id -> runBlocking { c.repo.deleteSession(id) } }
        }
    }
}
