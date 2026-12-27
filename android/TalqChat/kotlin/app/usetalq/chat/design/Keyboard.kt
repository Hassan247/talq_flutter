package app.usetalq.chat.design

import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.ime
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.changedToUp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalWindowInfo
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.drop

private class Keeper { var place: LayoutCoordinates? = null }

private val keepers = mutableSetOf<Keeper>()

/** Taps here leave the keyboard up. */
internal fun Modifier.keepsKeyboard(): Modifier = composed {
    val keeper = remember { Keeper() }
    DisposableEffect(keeper) {
        keepers += keeper
        onDispose { keepers -= keeper }
    }
    onGloballyPositioned { keeper.place = it }
}

/**
 * Closes the keyboard on a tap anywhere outside a text field. What was tapped still gets its tap.
 * A keyboard put away in another way leaves no field waiting to bring it back.
 */
internal fun Modifier.tapClosesKeyboard(): Modifier = composed {
    val focus = LocalFocusManager.current
    val window = LocalWindowInfo.current
    val density = LocalDensity.current
    val keyboard = WindowInsets.ime
    LaunchedEffect(focus, keyboard, density) {
        snapshotFlow { keyboard.getBottom(density) > 0 }.drop(1).collectLatest { isUp ->
            if (isUp) return@collectLatest
            // on the way from one field to another it can be gone for a moment
            delay(300)
            // and a menu over the page only hides it for as long as it is open
            if (keyboard.getBottom(density) == 0 && window.isWindowFocused) focus.clearFocus()
        }
    }
    var self: LayoutCoordinates? = null
    onGloballyPositioned { self = it }.pointerInput(focus) {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            while (true) {
                val change = awaitPointerEvent(PointerEventPass.Initial).changes.firstOrNull { it.id == down.id } ?: break
                if ((change.position - down.position).getDistance() > viewConfiguration.touchSlop) break
                if (change.changedToUp()) {
                    val at = self?.takeIf { it.isAttached }?.localToWindow(change.position) ?: break
                    if (keepers.none { it.place?.takeIf { place -> place.isAttached }?.boundsInWindow()?.contains(at) == true }) {
                        focus.clearFocus()
                    }
                    break
                }
            }
        }
    }
}

internal val isTyping: Boolean
    @Composable get() = WindowInsets.ime.getBottom(LocalDensity.current) > 0
