package com.ammarabdulaziz.silt

import com.ammarabdulaziz.silt.core.AIError
import com.ammarabdulaziz.silt.core.Advisor
import com.sun.net.httpserver.HttpServer
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import java.net.InetSocketAddress

/** Talks to a stand-in on this computer, never to the real service. */
class ClaudeTest {
    private var status = 200; private var reply = ""; private var sent = JSONObject(); private var beta = ""; private var key = ""
    private val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0).apply {
        createContext("/") { x ->
            val b = x.requestBody.readBytes().decodeToString(); if (b.isNotEmpty()) sent = JSONObject(b)
            beta = x.requestHeaders["anthropic-beta"]?.joinToString().orEmpty(); key = x.requestHeaders.getFirst("authorization").orEmpty()
            x.responseHeaders.add("content-type", "application/json"); x.responseHeaders.add("x-should-retry", "false"); val r = reply.toByteArray(); x.sendResponseHeaders(status, r.size.toLong()); x.responseBody.use { it.write(r) }
        }; start()
    }
    private val claude = Claude("test-key", "http://127.0.0.1:${server.address.port}")
    @After fun stop() = server.stop(0)

    private fun message(text: String, stop: String) = JSONObject().put("id", "msg_1").put("type", "message").put("role", "assistant").put("model", "claude-sonnet-5-6").put("stop_reason", stop).put("stop_sequence", JSONObject.NULL)
        .put("content", org.json.JSONArray().put(JSONObject().put("type", "thinking").put("thinking", "").put("signature", "x")).put(JSONObject().put("type", "text").put("text", text).put("citations", JSONObject.NULL))).put("usage", JSONObject().put("input_tokens", 1).put("output_tokens", 1)).toString()
    private fun norm(v: Any?): Any? = when (v) { is JSONObject -> v.keys().asSequence().associateWith { norm(v.get(it)) }; is org.json.JSONArray -> (0 until v.length()).map { norm(v.get(it)) }; else -> v }
    private fun ask() = runBlocking { claude.ask("rules", "question", Advisor.CHAT) }
    private fun fails(): String = try { ask(); "no error" } catch (e: AIError) { e.message!! }

    @Test fun sendsAndReads() {
        reply = message("""{"answer":"ok","items":[],"paths":[],"look":[]}""", "end_turn")
        assertEquals("ok", ask().getString("answer"))
        assertEquals("claude-sonnet-5-6", sent.getString("model")); assertEquals("rules", sent.getString("system")); assertEquals("default", sent.getString("fallbacks")); assertTrue(beta, "server-side-fallback" in beta); assertEquals("Bearer test-key", key)
        val f = sent.getJSONObject("output_config"); assertEquals("medium", f.getString("effort")); assertEquals("json_schema", f.getJSONObject("format").getString("type")); assertEquals(norm(Advisor.CHAT), norm(f.getJSONObject("format").getJSONObject("schema")))
        assertFalse(sent.has("thinking")); assertFalse(sent.has("temperature"))
    }
    @Test fun saysWhatWentWrong() {
        reply = message("", "refusal"); assertTrue(fails(), "declined" in fails())
        reply = message("{\"answer\":", "max_tokens"); assertTrue("too long" in fails())
        reply = message("{}", "schema_enforcement_failed"); assertTrue("incomplete" in fails())
        reply = message("not json", "end_turn"); assertTrue("could not be read" in fails())
        fun error(s: Int, t: String, m: String = "x") { status = s; reply = """{"type":"error","error":{"type":"$t","message":"$m"}}""" }
        error(401, "authentication_error"); assertTrue(fails(), "does not accept" in fails())
        error(429, "rate_limit_error"); assertTrue(fails(), "too many" in fails())
        error(529, "overloaded_error"); assertTrue(fails(), "busy" in fails())
        error(400, "invalid_request_error", "Your credit balance is too low"); assertTrue(fails(), "no credit" in fails())
        server.stop(0); assertTrue(fails(), "can't reach" in fails())
    }
}
