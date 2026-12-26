package com.ammarabdulaziz.silt

import com.ammarabdulaziz.silt.core.AIError
import com.ammarabdulaziz.silt.core.Engine
import com.anthropic.client.okhttp.AnthropicOkHttpClient
import com.anthropic.core.JsonValue
import com.anthropic.errors.AnthropicException
import com.anthropic.errors.AnthropicIoException
import com.anthropic.errors.AnthropicServiceException
import com.anthropic.errors.PermissionDeniedException
import com.anthropic.errors.RateLimitException
import com.anthropic.errors.UnauthorizedException
import com.anthropic.models.beta.AnthropicBeta
import com.anthropic.models.beta.messages.BetaJsonOutputFormat
import com.anthropic.models.beta.messages.BetaOutputConfig
import com.anthropic.models.beta.messages.BetaStopReason
import com.anthropic.models.beta.messages.MessageCreateParams
import com.anthropic.models.messages.Model
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.time.Duration

/** Asks Claude with the user's own API key. */
class Claude(key: String, address: String? = null) : Engine {
    private val client = AnthropicOkHttpClient.builder().apiKey(key).timeout(Duration.ofMinutes(4)).maxRetries(2).apply { address?.let { baseUrl(it) } }.build()

    /** Checks the key without asking anything, so it costs nothing. */
    suspend fun check() { call { client.models().retrieve(MODEL.asString()) } }

    override suspend fun ask(system: String, prompt: String, shape: JSONObject): JSONObject {
        val schema = BetaJsonOutputFormat.Schema.builder().apply { shape.keys().forEach { putAdditionalProperty(it, JsonValue.from(plain(shape.get(it)))) } }.build()
        val p = MessageCreateParams.builder().model(MODEL).maxTokens(16_000).system(system).addUserMessage(prompt)
            .outputConfig(BetaOutputConfig.builder().effort(BetaOutputConfig.Effort.MEDIUM).format(BetaJsonOutputFormat.builder().schema(schema).build()).build())
            // If Claude's safety checks decline a question by mistake, a second model gets to answer it.
            .addBeta(AnthropicBeta.SERVER_SIDE_FALLBACK_2026_07_01).fallbacksDefault().build()
        val m = call { client.beta().messages().create(p) }
        when (m.stopReason().orElse(null)) {
            BetaStopReason.END_TURN -> {}
            BetaStopReason.REFUSAL -> throw AIError("Claude declined to answer this. Try asking in another way.")
            BetaStopReason.MAX_TOKENS -> throw AIError("The answer was too long. Ask about something smaller.")
            else -> throw AIError("The answer came back incomplete. Try again.")
        }
        val text = m.content().mapNotNull { it.text().orElse(null)?.text() }.lastOrNull() ?: throw AIError("The answer was empty. Try again.")
        return try { JSONObject(text) } catch (_: JSONException) { throw AIError("The answer could not be read. Try again.") }
    }

    private suspend fun <T> call(f: () -> T): T = try { runInterruptible(Dispatchers.IO) { f() } }
        catch (e: UnauthorizedException) { throw AIError("Claude does not accept this API key. Check that you copied all of it.") }
        catch (e: PermissionDeniedException) { throw AIError("This API key may not use this model. Check it in the Claude Console.") }
        catch (e: RateLimitException) { throw AIError("Claude is getting too many questions from this key. Wait a minute and try again.") }
        catch (e: AnthropicServiceException) { throw AIError(if (e.statusCode() == 402 || "credit" in (e.message ?: "")) "The API key has no credit left. Add some in the Claude Console." else if (e.statusCode() >= 500) "Claude is busy right now. Try again in a minute." else "Claude could not answer (error ${e.statusCode()}).") }
        catch (e: AnthropicIoException) { throw AIError("Silt can't reach Claude. Check the internet connection.") }
        catch (e: AnthropicException) { throw AIError("The answer could not be read. Try again.") }

    companion object {
        val MODEL: Model = Model.CLAUDE_SONNET_5_6
        private fun plain(v: Any?): Any? = when (v) { is JSONObject -> v.keys().asSequence().associateWith { plain(v.get(it)) }; is JSONArray -> (0 until v.length()).map { plain(v.get(it)) }; else -> v }
    }
}
