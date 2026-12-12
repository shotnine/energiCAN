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
        assertEquals("P0123", Diagnostics.obdCode(0x01, 0x23))
        assertEquals("U0100", Diagnostics.obdCode(0xC1, 0x00))
        assertEquals(listOf(0x59, 0x02, 0xFF), Diagnostics.payload(listOf("00A", "0: 59 02 FF")))
    }

    @Test fun batteryPacksScaleTheChargingFigures() {
        val m = io.github.shotnine.energican.model.BatteryPack.all.associate { it.kWh to (it.chargeKWh to it.bikeEtaWh) }
        org.junit.Assert.assertEquals(mapOf(22.5 to (20.8 to 171.0), 21.5 to (19.9 to 163.0), 13.4 to (12.4 to 102.0)), m)
    }

    @Test fun landscapeKeepsRidingBlocksLeftAndBatteryFirst() {
        val L = io.github.shotnine.energican.model.RideLayout
        val rows = L.sections.map { listOf(it) }
        for (n in 2..3) {
            val (left, right) = L.landscape(rows, n)
            org.junit.Assert.assertEquals(listOf("modes", "indicators", "speed", "power", "powerBar"), left.flatten())
            org.junit.Assert.assertEquals("battery", right[0][0][0])
            org.junit.Assert.assertEquals(n - 1, right.size)
            org.junit.Assert.assertEquals(rows.flatten().toSet(), (left + right.flatten()).flatten().toSet())
        }
        org.junit.Assert.assertEquals(1, L.landscape(listOf(listOf("speed")), 3).second.size)
    }
}
