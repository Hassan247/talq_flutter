package app.usetalq.chat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.FilledTonalButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.LinkInteractionListener
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import app.usetalq.chat.core.Ask
import app.usetalq.chat.core.ChatStore
import app.usetalq.chat.core.Faq
import app.usetalq.chat.core.TalqError
import app.usetalq.chat.core.answer
import app.usetalq.chat.core.number
import app.usetalq.chat.core.quietly
import app.usetalq.chat.core.text
import app.usetalq.chat.design.Bar
import app.usetalq.chat.design.BarButton
import app.usetalq.chat.design.Bold
import app.usetalq.chat.design.BrandButton
import app.usetalq.chat.design.Frame
import app.usetalq.chat.design.Ghost
import app.usetalq.chat.design.Glyphs
import app.usetalq.chat.design.Haptics
import app.usetalq.chat.design.Notice
import app.usetalq.chat.design.Semibold
import app.usetalq.chat.design.Spinner
import app.usetalq.chat.design.Words
import app.usetalq.chat.design.ink
import app.usetalq.chat.design.keepsKeyboard
import app.usetalq.chat.design.look
import app.usetalq.chat.design.says
import app.usetalq.chat.design.textStyle
import kotlin.math.max
import kotlin.math.min
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay

/** Every article, with a search. */
@Composable
internal fun HelpPage(store: ChatStore, trail: Trail) {
    var search by rememberSaveable { mutableStateOf("") }
    var found by remember { mutableStateOf(store.faqs) }
    var next by remember { mutableStateOf<String?>(null) }
    var isLoading by remember { mutableStateOf(true) }
    var problem by remember { mutableStateOf<TalqError?>(null) }
    var tries by remember { mutableIntStateOf(0) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(search, tries) {
        problem = null
        isLoading = true
        if (search.isNotEmpty()) delay(300)
        try {
            val page = store.faqPage(search.trim(), null)
            found = page.faqs
            next = page.next
        } catch (stopped: CancellationException) {
            throw stopped
        } catch (error: Exception) {
            if (found.isEmpty() || search.isNotEmpty()) problem = TalqError.of(error)
        }
        isLoading = false
    }

    // the bar is the search box, as in the phone's own apps
    Frame({
        Row(
            Modifier.statusBarsPadding().padding(horizontal = 12.dp, vertical = 6.dp).fillMaxWidth().keepsKeyboard().height(56.dp).background(look.high, CircleShape).padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically,
        ) {
            BarButton(Glyphs.arrowBack, "Back", onClick = trail::back)
            BasicTextField(
                search, { search = it }, Modifier.weight(1f).padding(start = 4.dp).focusRequester(focus).says("Search"), textStyle = textStyle(16.5, color = ink), singleLine = true,
                keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Search), cursorBrush = SolidColor(look.accent),
            ) { field ->
                Box {
                    if (search.isEmpty()) Words("Search for answers", 16.5, color = look.secondary, lines = 1)
                    field()
                }
            }
            if (search.isNotEmpty()) BarButton(Glyphs.close, "Clear", size = 20) {
                search = ""
                focus.requestFocus()
            }
        }
    }) { edges ->
        val error = problem
        when {
            error != null -> Notice(Glyphs.unlink, "Can't load this", error.message, Modifier.padding(edges), "Try again") { tries++ }
            found.isNotEmpty() -> LazyColumn(Modifier.fillMaxSize(), contentPadding = edges, horizontalAlignment = Alignment.CenterHorizontally) {
                itemsIndexed(found, { _, faq -> faq.id }) { i, faq -> HelpLine(faq, i == 0, i == found.lastIndex) { trail.open(Page.Article(faq)) } }
                val after = next
                if (after != null) item("more") {
                    LaunchedEffect(after) {
                        val page = quietly { store.faqPage(search.trim(), after) } ?: return@LaunchedEffect
                        found = (found + page.faqs).distinctBy { it.id }
                        next = page.next
                    }
                    Box(Modifier.fillMaxWidth().padding(20.dp), Alignment.Center) { Spinner() }
                }
            }
            isLoading -> Column(Modifier.padding(edges), Arrangement.spacedBy(2.dp)) { repeat(6) { Ghost(Modifier.fillMaxWidth().height(56.dp), if (it == 0 || it == 5) 20 else 5) } }
            else -> Notice(Glyphs.search, "Nothing found", "Try other words, or ask us in a chat.", Modifier.padding(edges), store.workspace?.startLabel) { trail.newChat() }
        }
    }
}

/** One article, and whether it helped. */
@Composable
internal fun ArticlePage(store: ChatStore, trail: Trail, faq: Faq) = Frame({ Bar(trail::back) {} }) { edges ->
    var vote by rememberSaveable { mutableStateOf<Boolean?>(null) }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(edges), horizontalAlignment = Alignment.CenterHorizontally) {
        Column(Modifier.widthIn(max = 640.dp).fillMaxWidth(), Arrangement.spacedBy(18.dp)) {
            Words(faq.question, 27, Semibold, modifier = Modifier.padding(horizontal = 4.dp).semantics { heading() })
            Prose(faq.answer, Modifier.padding(horizontal = 4.dp))
            Column(Modifier.padding(top = 12.dp).fillMaxWidth().background(look.low, RoundedCornerShape(24.dp)).padding(20.dp), Arrangement.spacedBy(14.dp), Alignment.CenterHorizontally) {
                Words(if (vote == null) store.workspace?.faqHelpfulPrompt ?: "Was this helpful?" else if (vote == true) "Glad it helped" else "Sorry about that", 17, Semibold)
                if (vote == null) Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    for ((title, isGood) in listOf("👍  Yes" to true, "👎  No" to false)) FilledTonalButton({
                        Haptics.tap()
                        store.vote(faq, isGood)
                        vote = isGood
                    }, Modifier.weight(1f).height(48.dp)) { Words(title, 16, Semibold, look.accent) }
                } else if (vote == false) BrandButton("Ask us instead") { trail.newChat() }
            }
        }
    }
}

internal sealed interface Block {
    data class Heading(val text: String) : Block
    data class Text(val text: String) : Block
    data class Item(val mark: String, val text: String) : Block
}

/** Markdown in paragraphs, headings and lists. */
internal fun blocks(markdown: String): List<Block> {
    val blocks = mutableListOf<Block>()
    var isOpen = false
    for (raw in markdown.replace("\r", "").split("\n")) {
        val line = raw.trim()
        val dot = listOf("- ", "* ", "• ").firstOrNull(line::startsWith)
        val number = Regex("""^(\d+\.) """).find(line)
        when {
            line.isEmpty() -> isOpen = false
            line.startsWith("#") -> {
                blocks += Block.Heading(line.trimStart('#').trim())
                isOpen = false
            }
            dot != null || number != null -> {
                blocks += if (dot != null) Block.Item("•", line.removePrefix(dot)) else Block.Item(number!!.groupValues[1], line.substring(number.value.length))
                isOpen = true
            }
            else -> {
                when (val last = blocks.lastOrNull().takeIf { isOpen }) {
                    is Block.Text -> blocks[blocks.lastIndex] = Block.Text("${last.text}\n$line")
                    is Block.Item -> blocks[blocks.lastIndex] = last.copy(text = "${last.text}\n$line")
                    else -> blocks += Block.Text(line)
                }
                isOpen = true
            }
        }
    }
    return blocks
}

private val marks = Regex("""\[([^\]]+)]\(([^)\s]+)\)|\*\*(.+?)\*\*|__(.+?)__|`([^`]+)`|\*([^*\s][^*]*)\*|(?<!\w)_([^_\s][^_]*)_(?!\w)|(https?://[^\s)]+)""")

/** Bold, slanted, code and links inside a line. */
internal fun inline(text: String, link: Color, onLink: ((String) -> Unit)? = null): AnnotatedString = buildAnnotatedString {
    var from = 0
    for (match in marks.findAll(text)) {
        append(text.substring(from, match.range.first))
        from = match.range.last + 1
        val (name, address, strong, strong2, code, slanted, slanted2, plain) = match.destructured
        when {
            name.isNotEmpty() || plain.isNotEmpty() -> {
                val to = address.ifEmpty { plain }
                withLink(LinkAnnotation.Url(to, TextLinkStyles(SpanStyle(link, textDecoration = TextDecoration.Underline)), onLink?.let { open -> LinkInteractionListener { open(to) } })) { append(if (name.isEmpty()) plain else inline(name, link)) }
            }
            strong.isNotEmpty() || strong2.isNotEmpty() -> withStyle(SpanStyle(fontWeight = Bold)) { append(inline(strong + strong2, link, onLink)) }
            code.isNotEmpty() -> withStyle(SpanStyle(fontFamily = FontFamily.Monospace)) { append(code) }
            else -> withStyle(SpanStyle(fontStyle = FontStyle.Italic)) { append(inline(slanted + slanted2, link, onLink)) }
        }
    }
    append(text.substring(from))
}

@Composable
private fun Prose(markdown: String, modifier: Modifier) {
    val opener = LocalUriHandler.current
    val accent = look.accent
    fun read(text: String) = inline(text, accent) { runCatching { opener.openUri(it) } }
    val blocks = remember(markdown) { blocks(markdown) }
    SelectionContainer(modifier) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            blocks.forEach { block ->
                when (block) {
                    is Block.Heading -> Words(read(block.text), 19, Semibold, modifier = Modifier.padding(top = 6.dp))
                    is Block.Text -> Words(read(block.text), 16.5)
                    is Block.Item -> Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Words(block.mark, 16.5, Semibold, accent, Modifier.widthIn(min = 18.dp), align = TextAlign.End)
                        Words(read(block.text), 16.5)
                    }
                }
            }
        }
    }
}
