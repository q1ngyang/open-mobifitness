package org.openmobifitness.app

import android.content.Context
import android.content.ContextWrapper
import android.database.DatabaseErrorHandler
import android.database.sqlite.SQLiteDatabase
import android.graphics.Bitmap
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.openmobifitness.app.data.BackupTransfer
import org.openmobifitness.app.data.HistoryQuery
import org.openmobifitness.app.data.PortablePreferences
import org.openmobifitness.app.data.PreferenceGroup
import org.openmobifitness.app.data.Repository
import org.openmobifitness.app.data.StatisticsReport
import org.openmobifitness.core.*
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest
import java.util.UUID

/** Real Room + SharedPreferences + avatar storage, with a unique namespace per pass.
 * Optional -e profile_pair emit/return transfers only the synthetic archive. */
class ProfileArchiveTest {
    private val ctx = InstrumentationRegistry.getInstrumentation().targetContext
    private val owner = "43215767-f45a-42b2-8723-120ead09caf6"
    private val plans = listOf(
        Workout("rowingPair037", "Rudern, 划船", listOf(
            Step(Condition.STROKES,32.0,id="row-challenge",kind=StageKind.TRAINING,
                frequency=StageRange(HintMode.CUSTOM,18.0,24.0),heart=StageRange(HintMode.OFF)),
            Step(target=45.0,id="row-easy",kind=StageKind.RECOVERY)
        ),ownerUserId=owner,machine=Machine.ROWER,
            hints=WorkoutHints(PersonalRange(true,21.0),PersonalRange(true,upper=141.0),true,false)),
        Workout("tmPair037","1% \"Hügel\"",listOf(
            Step(Condition.DISTANCE,625.5,id="tm-ramp",kind=StageKind.WARMUP,
                frequency=StageRange(HintMode.OFF),heart=StageRange(HintMode.CUSTOM,101.0),
                speedTargetMps=2.75,inclineTargetPercent=-1.5)
        ),ownerUserId=owner,machine=Machine.TREADMILL,hints=WorkoutHints(vibration=true))
    )
    private val fields="DISTANCE,CALORIES,STROKE_RATE,HEART,POWER,PACE"
    private val savedDevices="""[{"address":"02:00:00:00:37:01","name":"QA Bike","machine":"BIKE","heart":false,"note":"Training"},{"address":"02:00:00:00:37:02","name":"QA HR","machine":"HEART","heart":true,"note":"Pulse"}]"""

    private suspend fun isolated(block:suspend (Repository)->Unit) {
        val key = "profile-test-"+UUID.randomUUID()
        val database = "$key.db"
        val names = java.util.Collections.synchronizedSet(mutableSetOf<String>())
        val root = File(ctx.cacheDir,key).also { check(it.mkdir()) }
        val scoped = object:ContextWrapper(ctx) {
            override fun getApplicationContext():Context = this
            override fun getFilesDir()=root
            override fun getSharedPreferences(name:String,mode:Int) =
                ctx.getSharedPreferences("$key-$name".also { names.add(it) },mode)
            override fun getDatabasePath(name:String)=ctx.getDatabasePath(database)
            override fun openOrCreateDatabase(name:String,mode:Int,factory:SQLiteDatabase.CursorFactory?,handler:DatabaseErrorHandler?) =
                ctx.openOrCreateDatabase(database,mode,factory,handler)
            override fun openOrCreateDatabase(name:String,mode:Int,factory:SQLiteDatabase.CursorFactory?) =
                ctx.openOrCreateDatabase(database,mode,factory)
        }
        val repo = Repository(scoped)
        try {
            assertEquals(database,File(requireNotNull(repo.db.openHelper.readableDatabase.path)).name)
            assertEquals(root,repo.avatars.directory.parentFile)
            block(repo)
        } finally {
            repo.db.close()
            ctx.deleteDatabase(database)
            names.forEach { ctx.deleteSharedPreferences(it) }
            root.deleteRecursively()
        }
    }

    private suspend fun archive(repo:Repository):ByteArray {
        val output = ByteArrayOutputStream()
        BackupTransfer.export(repo,output,PortablePreferences.exportShared(repo.preferences))
        return output.toByteArray()
    }

    // Only used for the paired simulator run. Both native exporters receive
    // exactly the same six completed records from the report fixture.
    private suspend fun reports(dir:File) = isolated { repo ->
        File(dir,"reports.zip").inputStream().use { input ->
            BackupTransfer.stage(ctx,repo,input).use { preview ->
                assertEquals(0L,preview.preview.conflicts)
                BackupTransfer.restore(repo,preview,emptySet())
            }
        }
        val data = repo.archive()
        assertEquals(6,data.sessions.size)
        assertEquals(366,data.samples.size)
        val config=android.content.res.Configuration(ctx.resources.configuration)
        config.setLocale(java.util.Locale.US)
        val english=ctx.createConfigurationContext(config)
        for (imperial in listOf(false,true)) {
            val file=File(dir,if(imperial) "imperial.csv" else "metric.csv")
            check(file.createNewFile())
            file.outputStream().use { out ->
                StatisticsReport.write(english,repo.history,HistoryQuery(),null,out,imperial)
            }
            val rows=Csv.read(file.readText())
            assertEquals(7,rows.size)
            assertTrue(rows.all { it.size==64 })
            assertEquals("Active time",rows[0][7])
            assertEquals(if(imperial) "Distance (mi)" else "Distance (km)",rows[0][9])
        }
    }
    @Test fun plansAndPhotoSurviveTransfer() {
        val mode = InstrumentationRegistry.getArguments().getString("profile_pair")
        val transfer = File(ctx.filesDir,"interop-plans")
        runBlocking {
            if (mode=="emit" && InstrumentationRegistry.getArguments().getString("report_pair")=="true") reports(transfer)
            var source = byteArrayOf()
            if (mode == "return") source=File(transfer,"ios.zip").readBytes()
            else isolated { repo ->
                val bitmap = Bitmap.createBitmap(512,512,Bitmap.Config.ARGB_8888)
                bitmap.eraseColor(0xff345678.toInt())
                val jpeg=ByteArrayOutputStream().also { check(bitmap.compress(Bitmap.CompressFormat.JPEG,90,it)) }.toByteArray()
                bitmap.recycle()
                val reference=MessageDigest.getInstance("SHA-256").digest(jpeg).joinToString("") { "%02x".format(it) }+".jpg"
                repo.avatars.file(reference).writeBytes(jpeg)
                val user=UserProfile(owner,"Mira · 跑步",61.5,6.25,"user",reference,1704067200123)
                assertEquals(3,repo.importArchive(Archive(workouts=plans,users=listOf(user))))
                check(repo.profilePreferences.forUser(owner).edit().putString("theme","dark")
                    .putBoolean("imperial",true).putStringSet("favorite_workouts",setOf("rowingPair037"))
                    .putString("expanded_metrics.ROWER",fields)
                    .putString("presets.demo.ELLIPTICAL","""{"machine":"ELLIPTICAL","values":[1,4,12,18]}""").commit())
                check(repo.preferences.edit().putString("language","de").putString("identity_policy","STARTUP")
                    .putBoolean("packet_logs",false).putString("saved_devices",savedDevices).commit())
                source=archive(repo)
            }
            isolated { repo ->
                check(repo.preferences.edit().putString("language","ja").putBoolean("packet_logs",true).commit())
                suspend fun load(groups:Set<PreferenceGroup>) = source.inputStream().use { input ->
                    BackupTransfer.stage(ctx,repo,input).use { preview ->
                        assertEquals(2L,preview.preview.workouts)
                        assertEquals(0L,preview.preview.conflicts)
                        BackupTransfer.restore(repo,preview,groups)
                    }
                }
                assertEquals(3L,load(emptySet()))
                assertEquals("ja",repo.preferences.getString("language",null))
                assertTrue(repo.preferences.getBoolean("packet_logs",false))
                assertFalse(repo.preferences.contains("saved_devices"))
                assertEquals(0L,load(setOf(PreferenceGroup.DEVICES)))
                assertEquals("de",repo.preferences.getString("language",null))
                assertEquals("STARTUP",repo.preferences.getString("identity_policy",null))
                assertFalse(repo.preferences.getBoolean("packet_logs",true))
                val devices=org.json.JSONArray(requireNotNull(repo.preferences.getString("saved_devices",null)))
                assertEquals(2,devices.length())
                assertEquals("02:00:00:00:37:01",devices.getJSONObject(0).getString("address"))
                assertEquals("Pulse",devices.getJSONObject(1).getString("note"))
                assertTrue(devices.getJSONObject(1).getBoolean("heart"))
                val saved=repo.archive()
                assertEquals(plans,saved.workouts.sortedBy { it.id })
                val user=saved.users.single()
                assertEquals(owner,user.id)
                assertEquals("Mira · 跑步",user.name)
                assertEquals(61.5,user.weightKg!!,0.0)
                assertEquals(6.25,user.met,0.0)
                assertEquals("user",user.metSource)
                assertEquals(1704067200123,user.createdAt)
                val values=PortablePreferences.validate(user.preferences).getJSONObject("values")
                assertEquals("dark",values.getString("theme"))
                assertTrue(values.getBoolean("imperial"))
                assertEquals("rowingPair037",values.getJSONArray("favorite_workouts").getString(0))
                assertEquals(fields,values.getString("expanded_metrics.ROWER"))
                assertEquals("[1,4,12,18]",org.json.JSONObject(values.getString("presets.demo.ELLIPTICAL")).getJSONArray("values").toString())
                repo.avatars.verify(user.avatar,repo.avatars.file(user.avatar).readBytes())
                if(mode=="emit" || mode=="return") {
                    transfer.mkdirs()
                    val file=File(transfer,if(mode=="emit") "android.zip" else "returned.zip")
                    check(file.createNewFile())
                    file.writeBytes(if(mode=="emit") source else archive(repo))
                }
            }
        }
    }
}
