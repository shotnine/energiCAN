package io.github.shotnine.energican.ui

import androidx.compose.foundation.Canvas
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

private data class V3(val x: Double, val y: Double, val z: Double) {
    operator fun plus(o: V3) = V3(x + o.x, y + o.y, z + o.z)
    operator fun minus(o: V3) = V3(x - o.x, y - o.y, z - o.z)
    operator fun times(k: Double) = V3(x * k, y * k, z * k)
    infix fun dot(o: V3) = x * o.x + y * o.y + z * o.z
    infix fun cross(o: V3) = V3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x)
    val length get() = sqrt(this dot this)
    fun normalized() = length.let { if (it > 1e-9) this * (1 / it) else V3(0.0, 0.0, 1.0) }
}

/**
 * A generic low-poly motorcycle built from simple shapes, drawn with flat shading and
 * painter's ordering. x forward, y left, z up, metres; the ground is z = 0.
 * The same shapes and numbers are in the iPhone app (Views/Bike3D.swift).
 */
private object BikeMesh {
    class Face(val pts: List<V3>, val color: V3)

    private val tire = V3(0.08, 0.08, 0.09); private val rim = V3(0.50, 0.52, 0.55); private val frame = V3(0.24, 0.25, 0.27)
    private val accent = V3(0.20, 0.78, 0.35); private val seat = V3(0.10, 0.10, 0.11); private val lens = V3(0.95, 0.95, 0.85)
    private val motor = V3(0.38, 0.39, 0.41)

    val faces: List<Face> = ArrayList<Face>().apply {
        fun cylinder(a: V3, b: V3, r: Double, n: Int, color: V3) {
            val d = (b - a).normalized()
            val helper = if (abs(d.z) < 0.9) V3(0.0, 0.0, 1.0) else V3(1.0, 0.0, 0.0)
            val u = (d cross helper).normalized(); val w = d cross u
            val ring = (0 until n).map { i -> val t = i.toDouble() / n * 2 * PI; (u * cos(t) + w * sin(t)) * r }
            for (i in 0 until n) {
                val j = (i + 1) % n
                add(Face(listOf(a + ring[i], a + ring[j], b + ring[j], b + ring[i]), color))
            }
            add(Face(ring.map { a + it }, color))
            add(Face(ring.reversed().map { b + it }, color))
        }
        fun extrude(profile: List<Pair<Double, Double>>, width: Double, color: V3) {
            val l = profile.map { V3(it.first, width / 2, it.second) }; val r = profile.map { V3(it.first, -width / 2, it.second) }
            add(Face(l, color)); add(Face(r.reversed(), color))
            for (i in profile.indices) { val j = (i + 1) % profile.size; add(Face(listOf(l[i], l[j], r[j], r[i]), color)) }
        }
        for ((x, w) in listOf(0.72 to 0.12, -0.72 to 0.18)) {
            cylinder(V3(x, w / 2, 0.31), V3(x, -w / 2, 0.31), 0.31, 20, tire)
            for (side in listOf(1.0, -1.0)) cylinder(V3(x, side * (w / 2 + 0.012), 0.31), V3(x, side * (w / 2 + 0.004), 0.31), 0.17, 14, rim)
        }
        cylinder(V3(-0.08, 0.14, 0.40), V3(-0.08, -0.14, 0.40), 0.16, 14, motor)
        for (y in listOf(0.10, -0.10)) {
            cylinder(V3(-0.72, y, 0.31), V3(-0.16, y * 0.8, 0.44), 0.035, 6, frame)      // swingarm
            cylinder(V3(0.72, y * 0.9, 0.31), V3(0.50, y * 0.9, 0.98), 0.028, 8, rim)    // fork
            cylinder(V3(-0.25, y * 2.2, 0.42), V3(-0.25, y * 1.5, 0.42), 0.015, 6, rim)  // pegs
            cylinder(V3(0.43, y * 3.4, 1.06), V3(0.43, y * 2.4, 1.06), 0.022, 8, seat)   // grips
        }
        cylinder(V3(0.43, 0.24, 1.06), V3(0.43, -0.24, 1.06), 0.016, 8, frame)            // bar
        extrude(listOf(0.46 to 0.72, 0.36 to 0.40, -0.18 to 0.38, -0.26 to 0.62, -0.20 to 0.82, 0.05 to 0.80), 0.34, frame)
        extrude(listOf(0.56 to 0.78, 0.50 to 1.00, 0.30 to 1.06, 0.05 to 1.02, -0.14 to 0.93, -0.06 to 0.76, 0.30 to 0.70), 0.36, accent)
        extrude(listOf(0.50 to 1.00, 0.64 to 0.96, 0.70 to 0.86, 0.60 to 0.78, 0.52 to 0.80), 0.24, accent)
        extrude(listOf(0.66 to 0.92, 0.705 to 0.87, 0.69 to 0.83, 0.64 to 0.86), 0.16, lens)
        extrude(listOf(-0.12 to 0.94, -0.56 to 0.91, -0.62 to 0.87, -0.56 to 0.85, -0.10 to 0.86), 0.27, seat)
        extrude(listOf(-0.50 to 0.86, -0.62 to 0.92, -0.88 to 1.00, -0.90 to 0.95, -0.55 to 0.78, -0.25 to 0.76), 0.20, accent)
        extrude(listOf(0.52 to 0.70, 0.72 to 0.69, 0.92 to 0.60, 0.90 to 0.57, 0.72 to 0.65, 0.54 to 0.66), 0.14, frame)
    }
}

/** Draws the bike leaned (degrees, + right) and pitched (degrees, + nose down), seen from [yaw] degrees round from ahead. */
@androidx.compose.runtime.Composable
fun Bike3D(roll: Double, pitch: Double, yaw: Double, modifier: Modifier = Modifier) {
    val desc = "Bike leaning %.0f degrees %s, pitched %.0f degrees".format(abs(roll), if (roll < 0) "left" else "right", abs(pitch))
    Canvas(modifier.semantics { contentDescription = desc }) { drawBike(roll, pitch, yaw) }
}

private fun DrawScope.drawBike(rollDeg: Double, pitchDeg: Double, yawDeg: Double) {
    val r = rollDeg * PI / 180; val p = pitchDeg * PI / 180; val y = yawDeg * PI / 180; val e = 14 * PI / 180
    val cr = cos(r); val sr = sin(r); val cp = cos(p); val sp = sin(p)
    val camC = V3(cos(e) * cos(y), cos(e) * sin(y), sin(e))
    val camR = V3(-camC.y, camC.x, 0.0).normalized()
    val camU = camC cross camR
    val target = V3(0.0, 0.0, 0.55)
    val light = V3(0.3, 0.5, 0.8).normalized()
    val scale = min(size.width.toDouble(), size.height * 1.6) / 2.8

    // Pitch about the chassis centre, then roll about the tyres' contact line.
    fun pose(q: V3): V3 {
        val z = q.z - 0.4
        val x1 = q.x * cp + z * sp; val z1 = -q.x * sp + z * cp + 0.4
        return V3(x1, q.y * cr - z1 * sr, q.y * sr + z1 * cr)
    }
    fun depth(q: V3) = (q - target) dot camC
    fun project(q: V3): Offset {
        val d = q - target
        val k = 7 / (7 - (d dot camC)) * scale
        return Offset((size.width / 2 + (d dot camR) * k).toFloat(), (size.height * 0.58 - (d dot camU) * k).toFloat())
    }

    // Ground grid and shadow, which don't lean.
    val grid = Color.White.copy(alpha = 0.07f)
    var gx = -1.5
    while (gx <= 1.5) { drawLine(grid, project(V3(gx, -1.0, 0.0)), project(V3(gx, 1.0, 0.0)), 1f); gx += 0.5 }
    var gy = -1.0
    while (gy <= 1.0) { drawLine(grid, project(V3(-1.5, gy, 0.0)), project(V3(1.5, gy, 0.0)), 1f); gy += 0.5 }
    val shift = -0.55 * sr / max(cr, 0.3)
    val shadow = Path()
    for (i in 0 until 24) {
        val t = i / 24.0 * 2 * PI
        val pt = project(V3(0.95 * cos(t), shift + 0.2 * sin(t), 0.0))
        if (i == 0) shadow.moveTo(pt.x, pt.y) else shadow.lineTo(pt.x, pt.y)
    }
    shadow.close()
    drawPath(shadow, Color.Black.copy(alpha = 0.45f))
    // Upright reference, so the lean reads at a glance.
    drawLine(Color.White.copy(alpha = 0.22f), project(V3(0.0, 0.0, 0.0)), project(V3(0.0, 0.0, 1.3)), 2f,
        pathEffect = PathEffect.dashPathEffect(floatArrayOf(8f, 8f)))

    class Drawn(val path: Path, val depth: Double, val color: Color)
    BikeMesh.faces.map { f ->
        val world = f.pts.map(::pose)
        val path = Path()
        var dsum = 0.0
        world.forEachIndexed { i, w ->
            val pt = project(w); dsum += depth(w)
            if (i == 0) path.moveTo(pt.x, pt.y) else path.lineTo(pt.x, pt.y)
        }
        path.close()
        val n = ((world[1] - world[0]) cross (world[2] - world[0])).normalized()
        val shade = 0.35 + 0.65 * abs(n dot light)
        Drawn(path, dsum / world.size, Color((f.color.x * shade).toFloat(), (f.color.y * shade).toFloat(), (f.color.z * shade).toFloat()))
    }.sortedBy { it.depth }.forEach {
        drawPath(it.path, it.color)
        drawPath(it.path, it.color, style = Stroke(1f))   // hides hairline seams
    }
}
