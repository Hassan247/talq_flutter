package app.usetalq.chat.design

import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Scaffold
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import kotlin.math.max
import kotlin.math.min
import kotlinx.coroutines.launch

/** One of the buttons in a bar. */
@Composable
internal fun BarButton(icon: Glyph, label: String, modifier: Modifier = Modifier, size: Number = 24, tint: Color = ink, onClick: () -> Unit) = IconButton(onClick, modifier) { Icon(icon, size, tint, label) }

/** The system's own bar at the top, see-through so that what is around it decides its colour. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun Bar(onBack: () -> Unit, actions: @Composable RowScope.() -> Unit = {}, icon: Glyph = Glyphs.arrowBack, name: String = "Back", title: @Composable () -> Unit) = TopAppBar(
    title, navigationIcon = { BarButton(icon, name, onClick = onBack) }, actions = actions,
    colors = TopAppBarDefaults.topAppBarColors(Color.Transparent, Color.Transparent),
)

/** A page under a bar, which takes a deeper colour once something has slid under it. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun Frame(bar: @Composable () -> Unit, content: @Composable (PaddingValues) -> Unit) {
    val moves = TopAppBarDefaults.pinnedScrollBehavior()
    Scaffold(
        Modifier.fillMaxSize().nestedScroll(moves.nestedScrollConnection),
        topBar = {
            val back by animateColorAsState(if (moves.state.contentOffset < -1f) look.container else look.page, label = "bar")
            Box(Modifier.fillMaxWidth().background(back)) { bar() }
        },
        containerColor = look.page, contentColor = look.ink, contentWindowInsets = WindowInsets(0, 0, 0, 0),
    ) { inner -> content(PaddingValues(start = 16.dp, end = 16.dp, top = inner.calculateTopPadding() + 8.dp, bottom = navigationBar + 20.dp)) }
}

/** Rows that belong together: each on its own surface, the first and last with the round corners. */
@Composable
internal fun GroupRow(isFirst: Boolean, isLast: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit, content: @Composable RowScope.() -> Unit) {
    val top = if (isFirst) 24.dp else 5.dp
    val bottom = if (isLast) 24.dp else 5.dp
    Row(
        modifier.widthIn(max = 640.dp).fillMaxWidth().padding(bottom = if (isLast) 0.dp else 2.dp).clip(RoundedCornerShape(top, top, bottom, bottom)).background(look.low)
            .clickable(role = Role.Button, onClick = onClick).padding(horizontal = 16.dp, vertical = 13.dp),
        Arrangement.spacedBy(14.dp), Alignment.CenterVertically, content,
    )
}

/** A sheet from the bottom. It leaves with a pull, a tap outside or the phone's own way back. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun Sheet(onClose: () -> Unit, isWhole: Boolean = false, content: @Composable ColumnScope.(close: (then: () -> Unit) -> Unit) -> Unit) {
    val state = rememberModalBottomSheetState(isWhole)
    val scope = rememberCoroutineScope()
    val close: (() -> Unit) -> Unit = { then ->
        scope.launch { state.hide() }.invokeOnCompletion {
            onClose()
            then()
        }
    }
    ModalBottomSheet(onClose, sheetState = state, containerColor = look.low, contentWindowInsets = { WindowInsets(0, 0, 0, 0) }) { Column(Modifier.tapClosesKeyboard().imePadding()) { content(close) } }
}

@Composable
internal fun Menu(isOpen: Boolean, onClose: () -> Unit, content: @Composable ColumnScope.() -> Unit) =
    DropdownMenu(isOpen, onClose, Modifier.widthIn(min = 180.dp), shape = Corners.large, containerColor = look.container, content = content)

@Composable
internal fun MenuRow(title: String, icon: Glyph, tint: Color = ink, onTap: () -> Unit) = DropdownMenuItem({ Words(title, 16, color = tint, lines = 1) }, onTap, leadingIcon = { Icon(icon, 22, tint) })

/** Over the whole screen, bars and all, always dark. */
@Composable
internal fun DarkScreen(onClose: () -> Unit, hidesStatusBar: Boolean, content: @Composable BoxScope.() -> Unit) = Dialog(onClose, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
    Cover(true, hidesStatusBar)
    Inked(Color.White) { Box(Modifier.fillMaxSize(), content = content) }
}

/** The same in the phone's own colours. */
@Composable
internal fun WholeScreen(onClose: () -> Unit, content: @Composable () -> Unit) = Dialog(onClose, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
    Cover(look.isDark, false)
    content()
}

@Composable
private fun Cover(isDark: Boolean, hidesStatusBar: Boolean) {
    val view = LocalView.current
    SideEffect {
        val window = (view.parent as? DialogWindowProvider)?.window ?: return@SideEffect
        window.setDimAmount(0f)
        WindowCompat.getInsetsController(window, view).run {
            isAppearanceLightStatusBars = !isDark
            isAppearanceLightNavigationBars = !isDark
            if (hidesStatusBar) hide(WindowInsetsCompat.Type.statusBars()) else show(WindowInsetsCompat.Type.statusBars())
        }
    }
}
