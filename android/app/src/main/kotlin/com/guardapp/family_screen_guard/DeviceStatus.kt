package com.guardapp.family_screen_guard

import android.content.Context
import android.util.Log
import com.google.android.gms.tasks.Tasks
import com.google.firebase.FirebaseApp
import com.google.firebase.auth.FirebaseAuth
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.TimeUnit

/**
 * Writes status fields to this phone's device doc so the parent sees tampering and
 * missed check-ins. Runs without the Flutter engine (VPN service, admin receiver), so it
 * uses the Firestore REST API with the child's own sign-in token; security rules apply
 * exactly as for the app. (The native Firestore SDK is avoided on purpose: touching it
 * before FlutterFire configures it would break the plugin.)
 */
object DeviceStatus {
    private const val TAG = "DeviceStatus"
    private const val PREFS = "device_status"

    /** Called from Flutter once paired; native code has no access to the Hive identity. */
    fun saveIdentity(context: Context, parentUid: String, deviceId: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString("parentUid", parentUid)
            .putString("deviceId", deviceId)
            .apply()
    }

    fun heartbeat(context: Context) = report(context, emptyMap())

    /** Records that protection was removed on the phone (blocking network call). */
    fun tampered(context: Context, reason: String) =
        report(context, mapOf("tamperReason" to reason, "protectionActive" to false), tamper = true)

    /**
     * Blocking; call off the main thread. Always stamps lastSeen with the server time.
     * Values may be String or Boolean.
     */
    fun report(context: Context, fields: Map<String, Any>, tamper: Boolean = false) {
        try {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val parentUid = prefs.getString("parentUid", null) ?: return
            val deviceId = prefs.getString("deviceId", null) ?: return
            if (FirebaseApp.getApps(context).isEmpty()) FirebaseApp.initializeApp(context)
            val user = FirebaseAuth.getInstance().currentUser ?: return
            val token = Tasks.await(user.getIdToken(false), 15, TimeUnit.SECONDS).token ?: return
            val project = FirebaseApp.getInstance().options.projectId ?: return

            val docName = "projects/$project/databases/(default)/documents/" +
                "users/$parentUid/devices/$deviceId"
            val firestoreFields = JSONObject()
            fields.forEach { (k, v) ->
                firestoreFields.put(k, when (v) {
                    is Boolean -> JSONObject().put("booleanValue", v)
                    else -> JSONObject().put("stringValue", v.toString())
                })
            }
            val transforms = JSONArray()
                .put(JSONObject().put("fieldPath", "lastSeen").put("setToServerValue", "REQUEST_TIME"))
            if (tamper) {
                transforms.put(JSONObject().put("fieldPath", "tamperedAt").put("setToServerValue", "REQUEST_TIME"))
            }
            val write = JSONObject()
                .put("update", JSONObject().put("name", docName).put("fields", firestoreFields))
                .put("updateMask", JSONObject().put("fieldPaths", JSONArray(fields.keys.toList())))
                .put("updateTransforms", transforms)
                .put("currentDocument", JSONObject().put("exists", true))
            val body = JSONObject().put("writes", JSONArray().put(write)).toString()

            val url = URL("https://firestore.googleapis.com/v1/projects/$project/databases/(default)/documents:commit")
            val conn = url.openConnection() as HttpURLConnection
            try {
                conn.requestMethod = "POST"
                conn.connectTimeout = 15000
                conn.readTimeout = 15000
                conn.doOutput = true
                conn.setRequestProperty("Authorization", "Bearer $token")
                conn.setRequestProperty("Content-Type", "application/json")
                conn.outputStream.use { it.write(body.toByteArray()) }
                val code = conn.responseCode
                if (code !in 200..299) Log.w(TAG, "Status report failed: HTTP $code")
            } finally {
                conn.disconnect()
            }
        } catch (e: Exception) {
            Log.w(TAG, "Status report failed: ${e.message}")
        }
    }
}
