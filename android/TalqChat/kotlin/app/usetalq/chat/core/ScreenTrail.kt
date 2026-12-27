package app.usetalq.chat.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * The screens of the app the customer opened, for the agent helping them. Only
 * names and times, sent a few at a time. [pause] is how long screens gather
 * before they go out, and [beat] how often it says the customer is still there.
 */
internal class ScreenTrail(
    private val scope: CoroutineScope,
    private val pause: Long = 5_000,
    private val beat: Long = 300_000,
    private val now: () -> Long = System::currentTimeMillis,
) {
    private class View(val name: String, val at: Long)

    /** Sends them, and tells whether they got there. */
    var send: (suspend (screens: List<Map<String, Any>>, hasLeft: Boolean) -> Boolean)? = null

    /** False while nobody is signed in yet, so they wait. */
    var canSend: () -> Boolean = { false }

    private var waiting = listOf<View>()
    private var current: String? = null
    private var isAway = false
    private var sending: Job? = null
    private var beating: Job? = null

    fun show(name: String) {
        val clean = name.trim()
        if (clean.isEmpty() || clean == current) return
        current = clean
        if (!isAway) add(clean)
    }

    private fun add(name: String) {
        waiting = (waiting + View(name, now())).takeLast(MOST)
        plan()
        if (beating == null) beating = scope.launch {
            while (true) {
                delay(beat)
                go(false)
            }
        }
    }

    /** Someone signed in, so what has waited can go. */
    fun ready() { if (waiting.isNotEmpty()) plan() }

    fun setActive(active: Boolean) {
        if (isAway != active) return
        isAway = !active
        if (active) {
            current?.let(::add)
            return
        }
        beating?.cancel()
        beating = null
        if (current == null) return
        sending?.cancel()
        scope.launch { go(true) }
    }

    /** Another customer's screens are not this one's. */
    fun clear() {
        sending?.cancel()
        beating?.cancel()
        beating = null
        waiting = emptyList()
        current = null
    }

    private fun plan() {
        sending?.cancel()
        sending = scope.launch {
            delay(pause)
            // on its own, so that the next screen does not stop it halfway
            scope.launch { go(isAway) }
        }
    }

    private suspend fun go(hasLeft: Boolean) {
        val send = send ?: return
        if (!canSend()) return
        val views = waiting
        waiting = emptyList()
        val at = now()
        val isThere = send(views.map { mapOf("name" to it.name, "secondsAgo" to ((at - it.at) / 1000).coerceAtLeast(0).toInt()) }, hasLeft)
        if (!isThere && views.isNotEmpty()) waiting = (views + waiting).takeLast(MOST)
    }

    private companion object { const val MOST = 30 }
}
