package org.openmobifitness.app

import android.os.SystemClock
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.*
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.openmobifitness.app.ble.*
import org.openmobifitness.core.*
import java.io.File

/** Uses the system's device states when available and rotation on ordinary phones. */
class PostureTest {
    @Test fun confirmationAndRecordingSurvivePostureChanges() {
        val inst=InstrumentationRegistry.getInstrumentation()
        val device=UiDevice.getInstance(inst)
        val c=(inst.targetContext.applicationContext as OpenMobiApp).controller
        val dir=File(inst.targetContext.getExternalFilesDir(null),"posture").apply { mkdirs() }
        val fold=device.executeShellCommand("cmd device_state print-states").contains("HALF_OPENED")
        val cover=InstrumentationRegistry.getArguments().getString("cover_size")
        val split=InstrumentationRegistry.getArguments().getString("split")=="true"
        require(!split || (!fold && android.os.Build.VERSION.SDK_INT==29 && device.displayWidth>device.displayHeight))
        require(cover==null || (fold && cover.matches(Regex("[0-9]{3,4}x[0-9]{3,4}"))))
        val initialSize=device.executeShellCommand("wm size").substringAfter("Override size: ","").trim()
        val openSize="${device.displayWidth}x${device.displayHeight}"
        fun waitFor(label:String, test:()->Boolean) {
            val end=SystemClock.elapsedRealtime()+90000
                while(SystemClock.elapsedRealtime()<end) {
                    if(test()) return
                    Thread.sleep(200)
                }
            assertTrue(label,test())
        }
        fun shot(label:String) {
            Thread.sleep(1800)
            val output=File(dir,"$label.png")
            val bitmap = (0 until 3).firstNotNullOfOrNull {
                inst.uiAutomation.takeScreenshot().also { if (it == null) Thread.sleep(500) }
            } ?: android.os.ParcelFileDescriptor.AutoCloseInputStream(
                inst.uiAutomation.executeShellCommand("screencap -p")
            ).use { android.graphics.BitmapFactory.decodeStream(it) }
            requireNotNull(bitmap) { "Capture unavailable after transition: $label" }
            try {
                output.outputStream().use { assertTrue(bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG,100,it)) }
            } finally { bitmap.recycle() }
            File(dir,"journal.txt").appendText("$label ${device.displayWidth}x${device.displayHeight} ${c.state.value.session?.elapsedMs}\n")
        }
        fun splitStack(role:String,activity:String):Int {
            val stacks=device.executeShellCommand("dumpsys activity activities").split("Stack #")
            return stacks.single { it.lineSequence().firstOrNull()?.contains("type=standard mode=split-screen-$role")==true &&
                it.contains(activity) }.substringBefore(':').toInt()
        }
        fun transition(index:Int) {
            if(split) {
                val log=File(dir,"journal.txt")
                fun command(value:String) {
                    val output=device.executeShellCommand(value)
                    log.appendText("$value\n$output\n")
                    assertFalse(output,output.contains("Error"))
                }
                if(index==1 && !device.executeShellCommand("dumpsys activity activities").contains("mode=split-screen-primary")) {
                    command("am start -W --windowingMode 3 -n ${inst.context.packageName}/${OverlayRotationActivity::class.java.name}")
                    command("am start -W --windowingMode 4 --activity-single-top --activity-clear-top -n ${inst.targetContext.packageName}/${MainActivity::class.java.name}")
                }
                val left=device.displayWidth*when(index) { 1->50; 2->35; else->65 }/100
                // API 29 accepts resize-docked-stack but can leave both tasks at 50%.
                val primary=splitStack("primary",OverlayRotationActivity::class.java.name)
                val secondary=splitStack("secondary",MainActivity::class.java.name)
                command("am stack resize $primary 0 0 ${left-5} ${device.displayHeight}")
                command("am stack resize $secondary ${left+5} 0 ${device.displayWidth} ${device.displayHeight}")
                var actual=0
                waitFor("resized split window") {
                    inst.runOnMainSync {
                        val registry=androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry.getInstance()
                        val activity=registry.getActivitiesInStage(androidx.test.runner.lifecycle.Stage.RESUMED)
                            .filterIsInstance<MainActivity>().singleOrNull()
                        actual=if(activity?.isInMultiWindowMode==true) activity.window.decorView.width else 0
                    }
                    kotlin.math.abs(actual-(device.displayWidth-left))<50
                }
                log.appendText("split $index actual width $actual\n")
            } else if(fold) {
                device.executeShellCommand("cmd device_state state $index")
                waitFor("state $index") { device.executeShellCommand("cmd device_state state").contains("identifier=$index") }
                // Some AVDs expose posture but don't apply their secondary display region.
                // Use the host-supplied cover geometry in addition to the real OS state.
                if(cover!=null) {
                    val size=if(index==1) cover else initialSize.ifEmpty { "reset" }
                    device.executeShellCommand("wm size $size")
                    val expected=if(index==1) cover else openSize
                    waitFor("display geometry $expected") { "${device.displayWidth}x${device.displayHeight}"==expected }
                }
                File(dir,"journal.txt").appendText(device.executeShellCommand("cmd device_state state")+"\n"+
                    device.executeShellCommand("wm size")+"\n")
            } else if(index==1) device.setOrientationLeft() else device.setOrientationNatural()
            // The display can change before the old Activity surface is replaced.
            val width=device.displayWidth
            val height=device.displayHeight
            waitFor("resumed window ${width}x$height") {
                var laidOut=false
                inst.runOnMainSync {
                    val registry=androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry.getInstance()
                    laidOut=registry.getActivitiesInStage(androidx.test.runner.lifecycle.Stage.RESUMED)
                        .filterIsInstance<MainActivity>().any {
                            val view=it.window.decorView
                            (if(split) it.isInMultiWindowMode else view.width==width && view.height==height) && !view.isLayoutRequested
                        }
                }
                laidOut
            }
            Thread.sleep(2500)
        }
        Configurator.getInstance().waitForIdleTimeout=100
        // In API 29 split mode the OS changes the task intent and ActivityScenario
        // loses lifecycle events. Track the actual resumed activity for that path.
        val scenario=if(split) null else ActivityScenario.launch(MainActivity::class.java)
        if(split) inst.startActivitySync(android.content.Intent(inst.targetContext,MainActivity::class.java)
            .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
        fun onCurrent(block:(MainActivity)->Unit) {
            if(scenario!=null) scenario.onActivity { block(it) }
            else inst.runOnMainSync {
                val registry=androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry.getInstance()
                block(registry.getActivitiesInStage(androidx.test.runner.lifecycle.Stage.RESUMED)
                    .filterIsInstance<MainActivity>().single())
            }
        }
        try {
            waitFor("ready") { c.state.value.ready }
            c.prepareRecordingFixture()
            onCurrent {
                c.dismissResult()
                c.setDemo(true)
                c.select(null)
                it.startTraining()
            }
            try {
                waitFor("training") { (c.state.value.session?.elapsedMs ?: 0)>2000 }
                val id=c.state.value.session!!.id
                val ctx=inst.targetContext.localized()
                val finish=By.desc(ctx.getString(R.string.finish_save))
                val note=By.text(ctx.getString(R.string.finish_note))
                shot("01-open")
                transition(1)
                shot("02-landscape-or-closed")
                assertEquals(id,c.state.value.session?.id)
                val button=device.wait(Until.findObject(finish),30000)
                assertNotNull("finish",button)
                button!!.click()
                assertTrue(device.wait(Until.hasObject(note),30000))
                shot("03-confirm")
                transition(2)
                shot("04-transition")
                assertEquals(id,c.state.value.session?.id)
                assertTrue("confirmation preserved",device.wait(Until.hasObject(note),15000))
                device.pressBack()
                assertTrue(device.wait(Until.gone(note),15000))
                transition(3)
                assertEquals(id,c.state.value.session?.id)
                shot("05-cancelled")
                device.wait(Until.findObject(finish),30000)!!.click()
                assertTrue(device.wait(Until.hasObject(note),30000))
                val confirm=device.wait(Until.findObjects(By.text(ctx.getString(R.string.finish_save))),30000)?.lastOrNull()
                assertNotNull("confirm",confirm)
                confirm!!.click()
                waitFor("saved") { c.state.value.session==null }
                val archive=runBlocking { c.repo.archive(id) }
                assertEquals(id,archive.sessions.single().id)
                assertTrue(archive.samples.isNotEmpty())
                assertTrue(archive.samples.zipWithNext().all { it.first.elapsedMs<it.second.elapsedMs })
                assertTrue("completed report",device.wait(Until.hasObject(By.text(ctx.getString(R.string.workout_saved))),45000))
                shot("06-saved")
                if (InstrumentationRegistry.getArguments().getString("pending")=="true") {
                    // A received control state only. Never initiate GATT from the test.
                    onCurrent { c.dismissResult(); c.exitControl(); c.setDemo(false) }
                    Thread.sleep(1500)
                    val sent=ResistanceControl(1,7.0).copy(send=ResistanceSend.SENT)
                    onCurrent {
                        c.ble.state.value=LinkState(name="MB-EP · UI fixture",phase="ready",
                            machine=Machine.ELLIPTICAL,protocol=Protocol.V1,range=ResistanceRange(1.0,24.0),
                            writable=true,metrics=Metrics(resistance=3.0),resistanceControl=sent)
                        c.state.value=c.state.value.copy(demo=false,controlOnly=true,pendingResistance=null,error=null)
                        it.page.value=0
                        it.focusTraining.value=true
                    }
                    val expected=ctx.getString(R.string.control_pending,"7")
                    // Compose virtual descendants can be missing from framework text
                    // searches. Traverse the actual visible accessibility hierarchy.
                    fun pendingVisible(index:Int):Boolean {
                        val file=File(dir,"pending-$index.xml")
                        // API 34 can return pre-scroll virtual nodes after a display change.
                        if (android.os.Build.VERSION.SDK_INT >= 34) inst.uiAutomation.clearCache()
                        device.dumpWindowHierarchy(file)
                        file.inputStream().use { stream ->
                            val xml=android.util.Xml.newPullParser()
                            xml.setInput(stream,"UTF-8")
                            while(xml.next()!=org.xmlpull.v1.XmlPullParser.END_DOCUMENT) {
                                if(xml.eventType!=org.xmlpull.v1.XmlPullParser.START_TAG || xml.name!="node") continue
                                if(xml.getAttributeValue(null,"package")!=ctx.packageName ||
                                    xml.getAttributeValue(null,"text")!=expected ||
                                    xml.getAttributeValue(null,"visible-to-user")!="true") continue
                                val rect=Regex("[0-9]+").findAll(xml.getAttributeValue(null,"bounds")).map { it.value.toInt() }.toList()
                                if(rect.size==4 && rect[0]<rect[2] && rect[1]<rect[3] &&
                                    rect[2]<=device.displayWidth && rect[3]<=device.displayHeight) return true
                            }
                        }
                        return false
                    }
                    for(index in 1..3) {
                        transition(index)
                        var visible=false
                        for (i in 0..6) {
                            if(pendingVisible(index)) { visible=true; break }
                            shot("search-$index-$i")
                            device.swipe(device.displayWidth*3/4,device.displayHeight*2/3,
                                device.displayWidth*3/4,device.displayHeight/4,24)
                        }
                        assertTrue("Missing visible status: $expected",visible)
                        assertEquals(sent,c.ble.state.value.resistanceControl)
                        assertNull(c.state.value.session)
                        shot("07-pending-$index")
                    }
                }
            } finally {
                if(cover!=null) device.executeShellCommand("wm size "+initialSize.ifEmpty { "reset" })
                if(fold) device.executeShellCommand("cmd device_state state reset") else device.unfreezeRotation()
                if(c.state.value.session!=null) runBlocking { c.finish().join() }
                inst.runOnMainSync { c.dismissResult(); c.exitControl(); c.ble.state.value=LinkState() }
            }
        } finally {
            // Close the actual activity before dismantling its secondary window.
            try {
                if(scenario!=null) scenario.close()
                else {
                    lateinit var last: MainActivity
                    onCurrent { last=it; it.finishAndRemoveTask() }
                    waitFor("split activity destroyed") {
                        var destroyed=false
                        inst.runOnMainSync { destroyed=last.isDestroyed }
                        destroyed
                    }
                }
            } finally {
                if(split && device.executeShellCommand("dumpsys activity activities").contains("mode=split-screen-primary")) {
                    val primary=splitStack("primary",OverlayRotationActivity::class.java.name)
                    device.executeShellCommand("am stack remove $primary")
                }
            }
        }
    }
}
