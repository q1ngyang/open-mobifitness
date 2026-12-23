package org.openmobifitness.app

import android.content.Context
import android.content.ContextWrapper
import android.database.DatabaseErrorHandler
import android.database.sqlite.SQLiteDatabase
import org.openmobifitness.app.data.BackupTransfer
import org.openmobifitness.app.data.Repository
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.openmobifitness.core.*
import java.io.File
import java.security.MessageDigest

/** Dedicated test device. Pass -e ios_csv true to exercise actual Simulator output. */
class CsvPairTest {
    @Test fun sessionThenSamplesRoundTrip() {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val external = InstrumentationRegistry.getArguments().getString("ios_csv") == "true"
        val fixture = Session(device="MB-EP · Demo", machine=Machine.ELLIPTICAL,
            protocol=Protocol.DEMO, demo=true, status="completed", elapsedMs=2000)
        fun read(name:String, fallback:()->String):String {
            if (!external) return fallback()
            val data = File(ctx.filesDir,"interop/$name.csv").readBytes()
            val digest = MessageDigest.getInstance("SHA-256").digest(data).joinToString("") { "%02x".format(it) }
            println("$name.csv sha256=$digest")
            return data.toString(Charsets.UTF_8)
        }
        val sessionCSV = read("sessions") { Exchange.sessions(listOf(fixture)) }
        val sampleCSV = read("samples") {
            Exchange.samples(listOf(Sample(fixture.id,1000,Metrics(resistance=0.0,heartBpm=110))))
        }
        val workout = Exchange.parse(sessionCSV).sessions.single()
        val samples = Exchange.parse(sampleCSV)
        assertTrue(workout.demo)
        assertEquals("MB-EP · Demo",workout.device)
        assertTrue(samples.samples.isNotEmpty())
        assertTrue(samples.samples.all { it.sessionId==workout.id && it.elapsedMs in 1..workout.elapsedMs })
        assertTrue(samples.samples.zipWithNext().all { it.first.elapsedMs < it.second.elapsedMs })
        // Standalone CSV never creates referenced users. Exercise the same
        // staging and restore calls as the picker, in a private Room database.
        val name = "csv-pair-"+java.util.UUID.randomUUID()+".db"
        val isolated = object:ContextWrapper(ctx) {
            override fun getApplicationContext(): Context = this
            override fun getDatabasePath(db:String):File = ctx.getDatabasePath(name)
            override fun openOrCreateDatabase(db:String,mode:Int,factory:SQLiteDatabase.CursorFactory?,handler:DatabaseErrorHandler?):SQLiteDatabase =
                ctx.openOrCreateDatabase(name,mode,factory,handler)
            override fun openOrCreateDatabase(db:String,mode:Int,factory:SQLiteDatabase.CursorFactory?):SQLiteDatabase =
                ctx.openOrCreateDatabase(name,mode,factory)
        }
        fun open() = Repository(isolated)
        var repo = open()
        try {
            runBlocking {
                assertNull(repo.history.session(workout.id))
                assertEquals(name,File(requireNotNull(repo.db.openHelper.readableDatabase.path)).name)
                suspend fun restore(csv:String):Long = csv.byteInputStream().use { input ->
                    BackupTransfer.stage(ctx,repo,input).use { stage ->
                        assertEquals(0L,stage.preview.conflicts)
                        BackupTransfer.restore(repo,stage,emptySet())
                    }
                }
                suspend fun reject(csv:String,reason:String) {
                    val error = runCatching { restore(csv) }.exceptionOrNull()
                    assertEquals(reason,error?.message)
                    assertNull(repo.history.session(workout.id))
                }
                reject(sampleCSV,"sample_reference")
                if(external) {
                    val owner = requireNotNull(workout.ownerUserId)
                    assertEquals(owner,workout.startedUserId)
                    assertEquals("QA",workout.startedUserName)
                    reject(sessionCSV,"user_reference")
                    val profile = UserProfile(owner,workout.startedUserName)
                    assertEquals(1,repo.importArchive(Archive(users=listOf(profile))))
                }
                assertEquals(1L,restore(sessionCSV))
                assertEquals(samples.samples.size.toLong(),restore(sampleCSV))
                repo.db.close()
                repo = open()
                assertEquals(0L,restore(sessionCSV))
                assertEquals(0L,restore(sampleCSV))
                val saved = repo.archive(workout.id)
                assertEquals(workout,saved.sessions.single())
                assertEquals(samples.samples,saved.samples)
                if (external) {
                    File(ctx.filesDir,"interop/returned-sessions.csv").writeText(Exchange.sessions(saved.sessions))
                    File(ctx.filesDir,"interop/returned-samples.csv").writeText(Exchange.samples(saved.samples))
                }
                println("Verified ${workout.elapsedMs} ms, ${saved.samples.size} rows, duplicate import added zero")
            }
        } finally {
            repo.db.close()
            ctx.deleteDatabase(name)
        }
    }
}
