package io.github.shotnine.energican

import io.github.shotnine.energican.ble.CanFilter
import io.github.shotnine.energican.ble.CanFrame
import io.github.shotnine.energican.ble.hex
import io.github.shotnine.energican.model.BikeClock
import io.github.shotnine.energican.model.ChargePlanner
import io.github.shotnine.energican.model.Diagnostics
import io.github.shotnine.energican.model.RangeEstimator
import io.github.shotnine.energican.model.RideModes
import io.github.shotnine.energican.model.SignalDef
import io.github.shotnine.energican.model.SignalWatcher
import io.github.shotnine.energican.model.TripStats
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar
import java.util.TimeZone

class LogicTest {
    private fun utc(y: Int, mo: Int, d: Int, h: Int, mi: Int, s: Int): Long =
        Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply { clear(); set(y, mo - 1, d, h, mi, s) }.timeInMillis

    @Test fun clockMatchesCapturedFrames() {
        assertEquals("94 FF 04 02 20 10 1A 00", BikeClock.frame(utc(2026, 8, 16, 4, 16, 0))!!.data.hex())
        assertEquals("94 FF 66 E8 20 10 1A 00", BikeClock.frame(utc(2026, 8, 16, 6, 3, 29))!!.data.hex())
        assertEquals(0x120, BikeClock.frame(utc(2026, 8, 16, 6, 3, 29))!!.id)
    }

    @Test fun parsesStandardAndExtendedFrames() {
        val f = CanFrame.parse("1094400000000000206", 1.0)!!
        assertEquals(0x109, f.id); assertFalse(f.extended); assertEquals(listOf(0x44, 0, 0, 0, 0, 0, 2, 6), f.data)
        val x = CanFrame.parse("18DAF110 0322F190", 1.0)!!
        assertTrue(x.extended); assertEquals(0x18DAF110, x.id); assertEquals(4, x.data.size)
        assertNull(CanFrame.parse("STOPPED", 1.0))
        assertNull(CanFrame.parse("BUFFER FULL", 1.0))
    }

    @Test fun filterGroupsPassEveryIdAndStaySmall() {
        val ids = listOf(0x101, 0x102, 0x109, 0x02C, 0x200, 0x203, 0x205, 0x610, 0x615, 0x620, 0x625, 0x10A, 0x121)
        val groups = CanFilter.groups(ids)
        for (id in ids) assertTrue("0x%03X passes".format(id), groups.any { it.passes(id) })
        for (g in groups) {
            val passed = (0..0x7FF).count { g.passes(it) }
            assertTrue("group $g passes $passed", passed <= 4)
        }
    }

    @Test fun rideModesDecodeOwnerCaptures() {
        fun f(b6: Int, b7: Int) = CanFrame(0x109, false, listOf(0, 0, 0, 0, 0, 0, b6, b7), 0.0)
        val m = RideModes()
        assertEquals("Eco", m.ingest(f(0x04, 0x00)).rideName)
        assertEquals("Urban", m.ingest(f(0x00, 0x02)).rideName)
        assertEquals("Rain", m.ingest(f(0x06, 0x04)).rideName)
        assertEquals("Sport", m.ingest(f(0x02, 0x06)).rideName)
        assertEquals("Off", m.ingest(f(0x04, 0x00)).regenName)
        assertEquals("Low", m.ingest(f(0x04, 0x02)).regenName)
        assertEquals("Medium", m.ingest(f(0x04, 0x04)).regenName)
        assertEquals("High", m.ingest(f(0x04, 0x06)).regenName)
    }

    @Test fun signalDecodesSignedBitFields() {
        val d = SignalDef(canId = "102", startByte = 4, length = 2, bigEndian = false, signed = true, scale = 0.1)
        assertEquals(-10.5, d.decode(listOf(0, 0, 0, 0, 0x97, 0xFF, 0, 0))!!, 1e-9)
        val bits = SignalDef(canId = "109", startByte = 6, length = 1, bitShift = 1, bitLength = 5)
        assertEquals(3.0, bits.decode(listOf(0, 0, 0, 0, 0, 0, 0x06, 0))!!, 1e-9)
        assertNull(SignalDef(startByte = 7, length = 2).decode(listOf(1, 2, 3)))
    }

    @Test fun plannerPicksLowestCurrentThatFinishes() {
        val i = ChargePlanner.Input(socPct = 20.0, capacityKWh = 21.5, slowAmps = 4, maxAmps = 15, availableHours = 12.0, balanceHours = 1.0)
        val r = ChargePlanner.plan(i)
        assertTrue(r.feasible)
        assertNotNull(r.fastAmps)
        assertTrue(r.totalHours <= 12.0 + 1e-9)
        // One amp less would not finish in time (unless already at the slow floor).
        if (r.fastAmps!! > 4) {
            val lower = ChargePlanner.packKW(r.fastAmps!! - 1, i)
            assertTrue(ChargePlanner.energyKWh(20.0, 80.0, 21.5) / lower + r.slowHours + 1.0 > 12.0)
        }
        assertFalse(ChargePlanner.plan(i.copy(availableHours = 1.0)).feasible)
        assertEquals("1 h 05 min", ChargePlanner.formatHours(65 / 60.0))
    }

    @Test fun rangeUsesWorseOfModelAndMeasured() {
        assertEquals(127.0, RangeEstimator.modelWhPerKm(100.0), 1e-9)
        val r = RangeEstimator.estimate(10.0, 100.0, 200.0, 10.0)!!
        assertTrue(r.usedMeasured); assertEquals(45.0, r.km, 0.01)
    }

    @Test fun tripCountsDistanceAndEnergy() {
        val t = TripStats()
        var odo = 1000.0
        repeat(3600) { odo += 0.1 / 3600 * 360; t.tick(odo, 10.0, 36.0, 80.0, false, 1.0) }
        assertEquals(35.99, t.trip(odo)!!, 0.001)   // counts from the first tick
        assertEquals(10_000.0, t.tripEnergyWh, 1.0)
        assertTrue(t.graph.isNotEmpty())
        val back = TripStats.fromJson(t.toJson())
        assertEquals(t.tripStartKm!!, back.tripStartKm!!, 1e-9)
    }

    @Test fun diagnosticsParsing() {
        assertEquals("P0123", io.github.shotnine.energican.model.FaultCode.format(0x01, 0x23))
        assertEquals("U0100", io.github.shotnine.energican.model.FaultCode.format(0xC1, 0x00))
        assertEquals(listOf(0x59, 0x02, 0xFF), Diagnostics.payload(listOf("00A", "0: 59 02 FF")))
    }

    @Test fun batteryPacksScaleTheChargingFigures() {
        val m = io.github.shotnine.energican.model.BatteryPack.all.associate { it.kWh to (it.chargeKWh to it.bikeEtaWh) }
        org.junit.Assert.assertEquals(mapOf(22.5 to (20.8 to 171.0), 21.5 to (19.9 to 163.0), 13.4 to (12.4 to 102.0)), m)
    }

    @Test fun landscapeLayoutIsKeptApartFromPortrait() {
        val all = io.github.shotnine.energican.model.RideLayout.sections + "sig:a"
        fun load(s: String, p: List<String> = all) = io.github.shotnine.energican.model.LandscapeLayout.load(s, p)
        val d = load("")
        assertEquals(listOf("modes", "indicators", "speed", "power", "powerBar"), d.left)
        assertEquals("battery", d.right.last())
        assertEquals(d, load(d.stored))
        val moved = d.switchSide("battery").switchSide("peaks").switchSide("peaks").move("speed", -1)
        assertEquals(moved, load(moved.stored))
        assertEquals("battery", moved.left.last()); assertEquals("peaks", moved.right.last()); assertEquals("speed", moved.left[1])
        assertEquals(listOf("sig:b", "battery"), load(d.stored, all + "sig:b").right.takeLast(2))   // new blocks go above the battery
        assertEquals(false, "sig:a" in load(d.stored, all - "sig:a").right)
        assertEquals(d, d.move("modes", -1)); assertEquals(all.toSet(), (moved.left + moved.right).toSet())
        val C = io.github.shotnine.energican.model.LandscapeLayout.Companion
        assertEquals(setOf("peaks"), C.hidden("*", "peaks")); assertEquals(emptySet<String>(), C.hidden("", "peaks"))
        val rows = d.right.map { listOf(it) }
        for (n in 1..2) assertEquals(n, C.columns(rows, n).size)
        assertEquals(rows, C.columns(rows, 2).flatten()); assertEquals(1, C.columns(emptyList(), 2).size)
    }

    @Test fun vinGivesModelYearAndPack() {
        val B = io.github.shotnine.energican.model.BikeVin.Companion
        fun vin(m: Char, y: Char = 'P') = "ZNN${m}2B1A0${y}S001234"
        val want = mapOf('G' to 13.4, 'V' to 13.4, 'S' to 13.4, 'P' to 21.5, 'L' to 21.5, 'R' to 21.5, 'D' to 21.5, 'T' to 21.5, 'Z' to 21.5, 'F' to 22.5, 'K' to null, 'X' to null)
        want.forEach { (c, k) -> B.parse(vin(c)).let { assertEquals(k, it.kWh); assertEquals(2023, it.year); assertEquals(c == 'X', it.model == null) } }
        "FGHJKLMNPRSTVWXYZ".forEachIndexed { i, c -> assertEquals(2015 + i, B.parse(vin('F', c)).year) }
        assertEquals("Experia", B.parse(" znnf2b1a0 ps-001234\n").model)
        for (bad in listOf("", "ZNNF2", "ZDMF2B1A0PS001234", "ZNNF2B1A0PSO01234"))
            org.junit.Assert.assertThrows(io.github.shotnine.energican.model.BikeVin.Problem::class.java) { B.parse(bad) }
    }

    @Test fun storedFaultCodes() {
        val F = io.github.shotnine.energican.model.FaultCode.Companion
        assertEquals(io.github.shotnine.energican.model.FaultCode.Reply.Silent, F.stored(listOf("NO DATA")))
        assertEquals(io.github.shotnine.energican.model.FaultCode.Reply.Codes(emptyList(), 0), F.stored(listOf("4300")))
        assertEquals(io.github.shotnine.energican.model.FaultCode.Reply.Codes(listOf("P0514", "U0111"), 0), F.stored(listOf("SEARCHING...", "43 02 05 14 C1 11")))
        assertEquals(io.github.shotnine.energican.model.FaultCode.Reply.Refused(0x11), F.stored(listOf("7F0311")))
        // 39 codes as one bike sends them, in an 80-byte reply whose last frame is padded.
        val reply = listOf(0x43, 0x27, 0x05, 0x62, 0x10, 0x00) + (1..37).flatMap { listOf(0x20, it) }
        val frames = listOf(reply.take(6)) + reply.drop(6).chunked(7).map { it + List(7 - it.size) { 0xAA } }
        val lines = listOf("050") + frames.mapIndexed { i, f -> "%X:".format(i % 16) + f.joinToString("") { "%02X".format(it) } }
        val got = F.stored(lines) as io.github.shotnine.energican.model.FaultCode.Reply.Codes
        assertEquals(39, got.codes.size); assertEquals(listOf("P0562", "P1000", "P2001"), got.codes.take(3)); assertEquals(0, got.missing)
        val cut = F.stored(lines.take(5)) as io.github.shotnine.energican.model.FaultCode.Reply.Codes
        assertEquals(39, cut.codes.size + cut.missing)
        assertEquals(153, F.all.size); assertEquals(153, F.all.map { it.code }.toSet().size); assertEquals(10, F.areas.size)
        assertEquals("Battery", F.find("p1046")!!.area); assertEquals(true, F.find("P0514")!!.lamp); assertEquals(null, F.find("P1050")!!.lamp)
        assertEquals(3, F.search("coolant pump").size)
    }

    /** Rides through [legs] at 5 Hz with the left signal on and returns when each alarm first fired. */
    private class Leg(val seconds: Double, val kmh: (Double) -> Double, val yaw: (Double) -> Double = { 0.0 })
    private fun ride(vararg legs: Leg, left: Boolean = true): Map<String, Double> {
        val w = SignalWatcher(); val fired = LinkedHashMap<String, Double>(); var now = 100.0
        val set = SignalWatcher.Settings(leftOnSeconds = 20.0, turn = true, lane = true, straightSeconds = 3.0)
        for (l in legs) for (i in 0 until (l.seconds * 5).toInt()) {
            val t = i / 5.0; now += 0.2
            val v = w.update(left, now, l.kmh(t), l.yaw(t) * 0.2, set)
            if (v.leftOn) fired.putIfAbsent("left", now - 100); if (v.turnDone) fired.putIfAbsent("turn", now - 100)
            if (v.laneDone) fired.putIfAbsent("lane", now - 100)
        }
        return fired
    }
    private fun hold(s: Double, kmh: Double) = Leg(s, { kmh })
    /** Heading swings out to [peak] degrees and back, as in a lane change. */
    private fun lane(s: Double, kmh: Double, peak: Double) =
        Leg(s, { kmh }, { t -> peak * Math.PI / s * Math.sin(2 * Math.PI * t / s) })

    @Test fun leanTurnFiresOnlyWhenUpright() {
        // Left signal, 40 km/h, no gyro: lean left 20° for 3 s, then upright.
        val set = SignalWatcher.Settings(leftOnSeconds = 20.0, turn = true, straightSeconds = 3.0)
        fun run(leanSide: Double): Double? {
            val w = SignalWatcher(); var t = 0.0; var first: Double? = null
            while (t < 15) {
                val lean = if (t >= 2 && t < 5) 20.0 * leanSide else 0.0
                val v = w.update(true, t, 40.0, null, set, lean)
                if (v.turnDone) { assertEquals(0.0, lean, 0.0); if (first == null) first = t }
                t += 0.2
            }
            return first
        }
        assertEquals(8.0, run(-1.0)!!, 0.3)    // leaned left: fires 3 s after upright
        assertNull(run(1.0))                  // leaned the other way: not a turn for this signal
        // Still leaned over in a long bend: "left on" waits.
        val w = SignalWatcher(); var t = 0.0; var leftOn = false
        while (t < 20) { if (w.update(true, t, 60.0, 0.0, set.copy(leftOnSeconds = 5.0, turn = false), -15.0).leftOn) leftOn = true; t += 0.2 }
        assertFalse(leftOn)
    }

    @Test fun waitingToTurnLeftStaysQuiet() {
        // Brake, wait 60 s at the light, turn, then the signal goes off.
        val f = ride(hold(5.0, 60.0), Leg(6.0, { 60 - it * 10 }), hold(60.0, 0.0), Leg(5.0, { 5 + it * 4 }, { 18.0 }), hold(2.0, 30.0))
        assertTrue("$f", f.isEmpty())
    }

    @Test fun laneChangeIntoTurnLaneStaysQuiet() {
        val f = ride(hold(2.0, 60.0), lane(4.0, 60.0, 5.0), Leg(6.0, { 60 - it * 10 }), hold(45.0, 0.0))
        assertTrue("$f", f.isEmpty())
    }

    @Test fun finishedLaneChangeFires() {
        for ((s, kmh, peak) in listOf(Triple(5.0, 100.0, 2.9), Triple(4.0, 60.0, 5.0), Triple(3.5, 45.0, 8.0))) {
            val f = ride(hold(3.0, kmh), lane(s, kmh, peak), hold(8.0, kmh))
            assertTrue("$kmh km/h: $f", (f["lane"] ?: 0.0) in (3 + s)..(3 + s + 4.5)); assertNull(f["left"])
        }
        assertNotNull(ride(hold(3.0, 100.0), lane(5.0, 100.0, -2.9), hold(8.0, 100.0), left = false)["lane"])
    }

    @Test fun bendsAndWrongWayAreNotLaneChanges() {
        assertNull(ride(Leg(15.0, { 90.0 }, { 1.0 }), hold(4.0, 90.0))["lane"])
        assertNull(ride(hold(3.0, 90.0), lane(5.0, 90.0, -3.0), hold(8.0, 90.0))["lane"])
    }

    @Test fun finishedTurnAndLeftOnFire() {
        assertNotNull(ride(hold(10.0, 0.0), Leg(5.0, { 5 + it * 4 }, { 18.0 }), hold(6.0, 40.0))["turn"])
        val f = ride(hold(60.0, 0.0), hold(30.0, 50.0))
        assertTrue("$f", f["left"]!! in 79.0..82.0)
    }

    @Test fun readsVinFromObdAndUdsReplies() {
        val vin = "ZNNRAAAA0NM000123"
        val ascii = vin.map { "%02X".format(it.code) }
        // Mode 09 PID 02, multi-frame as the ELM prints it with ATCAF1 and ATH0.
        val obd = listOf("014", "0: 49 02 01 " + ascii.take(3).joinToString(" "), "1: " + ascii.subList(3, 10).joinToString(" "),
            "2: " + ascii.subList(10, 17).joinToString(" "))
        assertEquals(vin, Diagnostics.vin(Diagnostics.payload(obd), listOf(0x49, 0x02)))
        val uds = listOf("014", "0: 62 F1 90 " + ascii.take(3).joinToString(" "), "1: " + ascii.drop(3).joinToString(" "))
        assertEquals(vin, Diagnostics.vin(Diagnostics.payload(uds), listOf(0x62, 0xF1, 0x90)))
        assertNull(Diagnostics.vin(Diagnostics.payload(listOf("NO DATA")), listOf(0x49, 0x02)))
        assertNull(Diagnostics.vin(Diagnostics.payload(listOf("7F 22 31")), listOf(0x62, 0xF1, 0x90)))
    }

    @Test fun serviceHistoryExports() {
        val t = utc(2026, 3, 14, 12, 0, 0)
        val e = listOf(io.github.shotnine.energican.model.ServiceEntry(date = t, km = 16093.44, kind = "Tyres", by = "Dealer, Milan", notes = "Front \"Pilot\" tyre\nand valve"))
        val csv = io.github.shotnine.energican.model.ServiceLog.csv(e, miles = true)
        assertEquals("Date,Service,Odometer (mi),Done by,Notes\r\n2026-03-14,Tyres,10000,\"Dealer, Milan\",\"Front \"\"Pilot\"\" tyre\nand valve\"\r\n", csv)
        val text = io.github.shotnine.energican.model.ServiceLog.text(e, io.github.shotnine.energican.model.ServiceLog.Bike("Eva Ribelle", 2022, ""), miles = false)
        assertTrue(text, text.startsWith("Service history: Energica Eva Ribelle 2022\n\n2026-03-14 · Tyres · 16093 km\nBy: Dealer, Milan"))
    }
}
