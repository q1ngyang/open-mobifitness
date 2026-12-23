import org.openmobifitness.core.*
import org.junit.Test
class AppleDecoderTest {
    @Test fun subscriptionAndControlAreSeparate() {
        val ep = AppleDecoder("MB-EP","ffe0")
        check(ep.setup("ffe0","ffe4",false,true)==6)
        check(ep.setup("ffe0","ffe3",true,false)==0)
        val v2 = AppleDecoder("MB-EP","8800,180d")
        check(v2.setup("180d","2a37",false,true)==2)
        check(v2.setup("8800","8811",false,true)==6)
        check(v2.setup("8800","8812",true,true)==3)
        check(AppleDecoder("MB-EP","1826").setup("1826","2ad9",false,true)==0)
        check(AppleDecoder("MOBI-B","fff0").setup("fff0","fff1",true,false)==0)
    }
    @Test fun mbEp() {
        val s=MobiSession(Protocol.V1,"MB-EP")
        val frame="ab04110b110009000001f40000037d".chunked(2).map { it.toInt(16).toByte() }.toByteArray()
        check(s.receive("ffe4",frame)!=null)
        check(s.machine==Machine.ELLIPTICAL)
        check(s.receive("ffe4",frame.copyOf(7))==null)
        val r=LegacyResistance()
        r.tick(7,24);r.tick(18,24);check(r.level==9)
    }
    private fun String.packet() = chunked(2).map { it.toInt(16).toByte() }.toByteArray()

    @Test fun onlyCapturedProfileCanSetLevels() {
        val frame = "ab04110b110009000001f40000037d".packet()
        val decoder = AppleDecoder("MB-EP","ffe0")
        check(!decoder.supportsLevel)
        check(decoder.input("ffe4",frame,1))
        check(decoder.reading(1).cadence == 60.0)
        check(decoder.freshLevel == 3.0)
        check(decoder.levelCommand(18)!!.contentEquals("ab03000b111209".packet()))
        check(decoder.levelCommand(25) == null && decoder.levelCommand(0) == null)
        check(!decoder.input("ffe4",frame.take(10).toByteArray(),5))
        check(decoder.freshLevel == null)
        check(decoder.reading(5001).cadence == null)
        check(decoder.reading(10001).heartBpm == null)
        for (name in listOf("MEH-01","MTH-01","MBH-01","MRH-01","MB-T01")) {
            val other = AppleDecoder(name,"ffe0")
            other.input("ffe4",frame,1)
            check(other.levelCommand(4) == null)
        }
    }
    @Test fun standardBikeAndHeart() {
        val decoder = AppleDecoder("Bike","1826,180d")
        check(decoder.input("2ad2","4400000078000000".packet(),0))
        check(decoder.reading(0).powerW == 0.0)
        check(decoder.reading(0).cadence == 60.0)
        check(decoder.input("2a37","017d00".packet(),100))
        check(decoder.reading(101).heartBpm == 125)
        check(!decoder.input("2a37","017d".packet(),102))
        check(decoder.levelCommand(2) == null)
    }
}

class AppleTelemetryTest {
    @Test fun resetAndWrap() {
        val t = AppleTelemetry("ROWER","FTMS",70.0,5.0)
        fun packet(d:Double,n:Int) = Metrics(distanceM=d,strokes=n,counterModuli=mapOf(MetricId.STROKES to 65536.0))
        t.observe(packet(125.0,65535),0,false,null)
        val a = t.observe(packet(127.0,0),1000,true,null)
        check(a.strokes == 1 && a.distanceM == 2.0)
        val b = t.observe(packet(2.0,3000),1000,true,null)
        check(b.strokes == 1 && b.distanceM == 2.0)
        t.rebase()
        check(t.observe(packet(25.0,3002),1000,true,null).distanceM == 2.0)
    }
    @Test fun weightAndRebase() {
        val t = AppleTelemetry("BIKE","DEMO",80.0,6.0)
        val movement = Metrics(speedMps=2.0)
        val r = t.observe(movement,1000,true,null)
        check(r.distanceM == 2.0 && r.distanceEstimated && t.caloriesEstimated && t.energyModel == "met")
        check(kotlin.math.abs(r.caloriesKcal!! - 0.14) < 1e-10)
        val restored = AppleTelemetry("BIKE","DEMO",80.0,6.0)
        restored.restore(r,true,true,"met")
        val mixed = restored.observe(Metrics(distanceM=100.0,caloriesKcal=10.0),1000,true,null)
        check(mixed.distanceM == 2.0 && restored.energyModel == "mixed")
    }
}

class AppleControlTest {
    private fun String.packet() = chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    private fun AppleDecoder.accept(key:String,hex:String) = input(key,hex.packet(),100)
    @Test fun atRSubtypeAndTemplateAreRequired() {
        for (name in listOf("AT-R66146","Other")) {
            val d=AppleDecoder(name,"ffe0")
            check(!d.allowsLevel && d.target(1.0)==null)
            check(d.accept("ffe4","ab04010a016401000003e80064"))
            check(!d.feedbackExpected && d.freshLevel == null)
            check(d.target(0.0)==null && d.target(2.5)==null)
            if (name=="Other") check(!d.allowsLevel) else {
                check(d.target(1.0)!!.contentEquals("ab03000a010101".packet()))
                d.confirmSetpoint(1.0)
                check(d.reading(100).resistance==null)
            }
        }
    }
    @Test fun typeAndFeaturePrecedeWrites() {
        val d=AppleDecoder("MB-B","8800")
        d.accept("8806","050020")
        check(!d.allowsLevel)
        d.accept("8802","0a15")
        d.accept("8801","02")
        check(d.feedbackExpected)
        check(d.prerequisite()!!.contentEquals("118207".packet()))
        check(d.target(0.0)!!.contentEquals("020100".packet()))
        check(d.target(32.0)!!.contentEquals("020220".packet()))
        check(d.target(33.0)==null && d.target(3.5)==null)
        check(d.statusCommand(1)!!.contentEquals("04".packet()))
        d.accept("8806","010020")
        check(!d.allowsLevel)
        d.accept("8806","05")
        check(!d.allowsLevel)
    }
    @Test fun neverMotorOrFoldEvenWithWritableResistanceMetadata() {
        val d=AppleDecoder("MB-T","8800,8900")
        d.accept("8802","0c12"); d.accept("8801","02"); d.accept("8806","050020")
        d.accept("8901","04"); d.accept("8902","030101")
        check(d.foldReported && d.foldPosition==1 && !d.mechanicalWriteAllowed)
        d.accept("8902","03010a")
        check(d.foldPosition==null && !d.mechanicalWriteAllowed)
        check(d.target(4.0)==null && d.prerequisite()==null)
        for (status in 0..2) check(d.statusCommand(status)==null)
        d.accept("8802","0a15")
        check(!d.healthy && d.target(1.0)==null)
    }
    @Test fun standardAndVendorFtmsNeverWrapOrAssumeControl() {
        for (name in listOf("Bike","MB-B")) {
            val d=AppleDecoder(name,"1826")
            check(d.accept("2ad2","64008403780006000000"))
            d.accept("2ad6","0000f0000500")
            check(!d.allowsLevel)
            d.accept("2acc","0000000004000000")
            val standard=name=="Bike"
            check(d.requiresResponse==standard)
            check(d.target(3.5)!!.contentEquals((if(standard) "042300" else "0423").packet()))
            check(d.target(3.2)==null)
            d.accept("2ad6","000040010500")
            check(d.allowsLevel==standard)
            d.accept("2ada","ff")
            check(d.revoked && !d.allowsLevel && d.target(3.5)==null)
        }
    }
    @Test fun huantongWeightAndSetpointAreNotMeasuredLevels() {
        val d=AppleDecoder("MOBI-E01","fff0")
        check(d.initializeWeight(70)!!.contentEquals("40009a4620".packet()))
        check(d.initializeWeight(301)==null && !d.allowsLevel)
        check(d.accept("fff1","000100600000000000000000"))
        check(d.target(4.0)!!.contentEquals("20c10400e5".packet()))
        d.confirmSetpoint(4.0)
        check(!d.feedbackExpected && d.reading(100).resistance==null)
    }
}

class AppleBaselineTest {
    private fun String.bytes()=chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    @Test fun compareV1AdapterAgainstShippedApk() {
        fun replay(rows:List<String>,kind:String) {
            val data=rows.filterNot { it.startsWith('#') }
            val header=data.first().split('\t')
            var commands=0
            data.drop(1).forEachIndexed { index,line ->
                val fields=header.zip(line.split('\t')).toMap()
                val bytes=fields.getValue("packet").bytes()
                val adapter=AppleDecoder("MB-EP","ffe0")
                fun compare(key:String,value:Number?) {
                    val expected=fields.getValue(key).toDoubleOrNull()
                    check(if (expected==null) value==null else value!=null && kotlin.math.abs(expected-value.toDouble())<=1e-9) {
                        "$kind row $index, $key"
                    }
                }
                check(adapter.input("ffe4",bytes,100))
                val reading=adapter.reading(100)
                compare("Cadence",reading.cadence)
                compare("Resistance",reading.resistance)
                compare("HeartBpm",reading.heartBpm)
                compare("maximum",adapter.levels?.max)
                check(adapter.equipment=="ELLIPTICAL")
                val expected=fields.getValue("commands").split(',')
                check(expected.size==24)
                expected.forEachIndexed { i,hex ->
                    check(adapter.target((i+1).toDouble())?.contentEquals(hex.bytes())==true) { "$kind row $index level "+(i+1) }
                    commands++
                }
                check(adapter.target(0.0)==null && adapter.target(25.0)==null)
                if (reading.resistance!=null) {
                    adapter.activeSecond()
                    check(adapter.input("ffe4",bytes,1100))
                    compare("PowerW",adapter.reading(1100).powerW)
                    compare("energyPower",adapter.energyPower)
                }
                check(adapter.reading(11101).heartBpm==null)
                check(adapter.reading(11101).resistance==null)
            }
            println("Apple adapter $kind rows="+(data.size-1)+" commands=$commands")
        }
        replay(javaClass.getResourceAsStream("/oracle/v011-baseline.tsv")!!.bufferedReader().use { it.readLines() },"public")
        System.getenv("OPENMOBI_PRIVATE_V1_BASELINE_TSV")?.let { replay(java.io.File(it).readLines(),"private") }
    }
}

class AppleSmallEquipmentTest {
    @Test fun officialEquipmentCallbacksDoNotExposeMotorOrResistanceControl() {
        val lines=javaClass.getResourceAsStream("/oracle/equipment-intl-2.1.14.tsv")!!
            .bufferedReader().use { it.readLines().filterNot { text -> text.startsWith('#') } }
        val header=lines.first().split('\t')
        val entries=lines.drop(1).map { header.zip(it.split('\t')).toMap() }
        check(entries.size==1662)
        entries.groupBy { it.getValue("scenario") }.values.forEach { rows ->
            val first=rows.first()
            val subtype=first.getValue("subtype").toInt()
            val s=AppleDecoder("MOBI-B","8800")
            s.input("8802",byteArrayOf(16,subtype.toByte()),0)
            s.input("8801",byteArrayOf(first.getValue("upload").toByte()),0)
            check(s.equipment==if (subtype==1) "JUMP_ROPE" else "DUMBBELL")
            check(s.setup("8800","8813",false,true)==6)
            rows.groupBy { it.getValue("packetIndex") }.values.forEachIndexed { i,group ->
                val packet=group.first()
                val bytes=packet.getValue("packet").chunked(2).map { it.toInt(16).toByte() }.toByteArray()
                val key=packet.getValue("characteristic")
                val instant=i.toLong()+10
                check(s.input(key,bytes,instant))
                val reading=s.reading(instant)
                group.forEach { item ->
                    val field=item.getValue("field")
                    val n=(Metrics::class.java.getMethod("get"+field).invoke(reading) as Number).toDouble()
                    check(kotlin.math.abs(item.getValue("expected").toDouble()-n)<1e-9) { "$subtype packet $i $field" }
                }
                check(!s.allowsLevel && s.target(1.0)==null && s.statusCommand(1)==null && !s.mechanicalWriteAllowed)
                check(!s.input(key,bytes.copyOf(bytes.size-1),instant))
            }
            println("Official equipment "+s.equipment+" mode "+first.getValue("upload")+" fields "+rows.size)
        }
    }
}

class ApplePulseTest {
    @Test fun secondaryHasItsOwnExpiryAndEquipmentRemainsIndependent() {
        val machine=AppleDecoder("MB-EP","ffe0")
        val band=AppleDecoder("Pulse","180d,180f")
        fun bpm(now:Long)=band.pulse(now) ?: machine.pulse(now)
        val frame="ab04110b110009000001f40000037d".chunked(2).map { it.toInt(16).toByte() }.toByteArray()
        check(band.input("2a37",byteArrayOf(0,94),50))
        check(!band.input("2a37",byteArrayOf(0,0),300))
        check(!band.input("2a37",byteArrayOf(1,11),500))
        check(!band.input("2a37",byteArrayOf(1,0,1),600))
        check(!band.input("2a19",byteArrayOf(80),650))
        check(machine.input("ffe4",frame,2500))
        check(machine.pulse(2500)==125 && bpm(10049)==94)
        check(machine.reading(10050).cadence==null && bpm(10050)==125)
        check(bpm(12500)==null)
        check(band.input("2a37",byteArrayOf(1,104,0),12600))
        check(bpm(12600)==104)
        check(machine.input("ffe4",frame,12700))
        machine.clearUser()
        band.clearUser()
        check(bpm(12800)==null && machine.freshLevel==null)
        check(machine.reading(12800).cadence==null && machine.target(8.0)==null)
        check(machine.equipment=="ELLIPTICAL" && machine.input("ffe4",frame,12900))
        check(machine.target(8.0)!=null && bpm(12900)==125)
    }
}
