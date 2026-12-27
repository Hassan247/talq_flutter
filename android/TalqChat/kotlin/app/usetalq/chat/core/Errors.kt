package app.usetalq.chat.core

import java.io.IOException
import java.net.ConnectException
import java.net.NoRouteToHostException
import java.net.UnknownHostException

/** Something that went wrong, in words that can be shown to a customer. */
class TalqError(
    val code: Code,
    /** What was asked never got off this phone, so asking again cannot do it twice. */
    internal val neverLeft: Boolean = false,
) : Exception(code.words) {
    enum class Code(internal val words: String) {
        NETWORK("No connection. Check your internet and try again."),
        IDENTITY_REQUIRED("Please sign in to chat with us."),
        INVALID_IDENTITY("We could not confirm your account. Please sign in again."),
        INVALID_API_KEY("Chat is not set up correctly in this app."),
        SESSION_EXPIRED("Your chat session expired. Please try again."),
        UPLOAD_FAILED("The file could not be sent."),
        FILE_TOO_LARGE("This file is too large. Please choose a smaller one."),
        UNSUPPORTED_FILE("This file type is not supported."),
        UNKNOWN("Something went wrong. Please try again."),
    }

    override val message: String get() = code.words

    /** Trying again later can help. */
    internal val isPassing: Boolean get() = code == Code.NETWORK

    internal companion object {
        /** Reads what the server said. */
        fun said(text: String): TalqError {
            val said = text.lowercase()
            fun has(vararg words: String) = words.any { it in said }
            return TalqError(
                when {
                    has("signed identity token is required") -> Code.IDENTITY_REQUIRED
                    has("invalid identity token", "visitor identity is not set up") -> Code.INVALID_IDENTITY
                    has("invalid workspace context") -> Code.INVALID_API_KEY
                    has("api key", "revoked") -> if (has("visitor token")) Code.SESSION_EXPIRED else Code.INVALID_API_KEY
                    has("not authenticated", "unauthorized", "unauthenticated", "token expired", "invalid token", "session") -> Code.SESSION_EXPIRED
                    has("too large", "payload", "exceeds") -> Code.FILE_TOO_LARGE
                    has("unsupported", "file type") -> Code.UNSUPPORTED_FILE
                    else -> Code.UNKNOWN
                },
            )
        }

        fun of(error: Throwable, otherwise: Code = Code.UNKNOWN): TalqError = when (error) {
            is TalqError -> if (error.code == Code.UNKNOWN) TalqError(otherwise) else error
            // a line that broke or took too long may still have carried it over
            is IOException -> TalqError(Code.NETWORK, error is UnknownHostException || error is ConnectException || error is NoRouteToHostException)
            else -> TalqError(otherwise)
        }
    }
}
