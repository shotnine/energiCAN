package io.github.shotnine.energican.ui

import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput

fun Modifier.longPress(action: () -> Unit): Modifier = pointerInput(Unit) { detectTapGestures(onLongPress = { action() }) }
