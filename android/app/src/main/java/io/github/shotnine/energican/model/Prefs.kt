package io.github.shotnine.energican.model

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.structuralEqualityPolicy

/** App settings in SharedPreferences, exposed as Compose state that writes through. */
object Prefs {
    lateinit var sp: SharedPreferences
        private set
    private val cache = HashMap<String, MutableState<*>>()

    fun init(context: Context) {
        if (!::sp.isInitialized) sp = context.getSharedPreferences("settings", Context.MODE_PRIVATE)
    }

    fun has(key: String) = sp.contains(key)

    @Suppress("UNCHECKED_CAST")
    fun bool(key: String, default: Boolean): MutableState<Boolean> =
        cache.getOrPut(key) { WriteThrough(sp.getBoolean(key, default)) { sp.edit().putBoolean(key, it).apply() } } as MutableState<Boolean>

    @Suppress("UNCHECKED_CAST")
    fun int(key: String, default: Int): MutableState<Int> =
        cache.getOrPut(key) { WriteThrough(sp.getInt(key, default)) { sp.edit().putInt(key, it).apply() } } as MutableState<Int>

    @Suppress("UNCHECKED_CAST")
    fun double(key: String, default: Double): MutableState<Double> =
        cache.getOrPut(key) {
            WriteThrough(java.lang.Double.longBitsToDouble(sp.getLong(key, default.toRawBits()))) {
                sp.edit().putLong(key, it.toRawBits()).apply()
            }
        } as MutableState<Double>

    @Suppress("UNCHECKED_CAST")
    fun string(key: String, default: String): MutableState<String> =
        cache.getOrPut(key) { WriteThrough(sp.getString(key, default) ?: default) { sp.edit().putString(key, it).apply() } } as MutableState<String>
}

private class WriteThrough<T>(initial: T, private val save: (T) -> Unit) : MutableState<T> {
    private val inner = mutableStateOf(initial, structuralEqualityPolicy())
    override var value: T
        get() = inner.value
        set(v) { if (v != inner.value) { inner.value = v; save(v) } }
    override fun component1(): T = value
    override fun component2(): (T) -> Unit = { value = it }
}

