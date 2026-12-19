package com.guardapp.family_screen_guard

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.os.Bundle
import android.view.Gravity
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

/** Full-screen "time's up" page shown over an app that's over its limit. */
class BlockActivity : Activity() {
    companion object {
        const val EXTRA_APP_NAME = "app_name"
        const val EXTRA_PACKAGE = "package"
    }

    override fun onResume() {
        super.onResume()
        // Once this screen covers the app, it's in the background and can be shut down.
        // That drops its open connections and buffered video (and picture-in-picture),
        // so there's nothing left to play; its internet stays cut, so it can't reload.
        val pkg = intent.getStringExtra(EXTRA_PACKAGE) ?: return
        if (pkg == packageName) return
        window.decorView.postDelayed({
            try {
                getSystemService(android.app.ActivityManager::class.java)
                    ?.killBackgroundProcesses(pkg)
            } catch (e: Exception) {
                android.util.Log.w("BlockActivity", "Could not stop $pkg: ${e.message}")
            }
        }, 700)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        render()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        render()
    }

    private fun render() {
        val name = intent.getStringExtra(EXTRA_APP_NAME) ?: "This app"
        val pad = (24 * resources.displayMetrics.density).toInt()
        val layout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(pad, pad, pad, pad)
            setBackgroundColor(Color.parseColor("#1F3A4D"))
        }
        layout.addView(TextView(this).apply {
            text = "⏰"
            textSize = 56f
            gravity = Gravity.CENTER
        })
        layout.addView(TextView(this).apply {
            text = "$name time is up for today"
            textSize = 24f
            setTypeface(typeface, Typeface.BOLD)
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
            setPadding(0, pad, 0, pad / 2)
        })
        layout.addView(TextView(this).apply {
            text = "It opens again tomorrow. Ask a parent if you need more time."
            textSize = 16f
            setTextColor(Color.parseColor("#D6E4EE"))
            gravity = Gravity.CENTER
            setPadding(0, 0, 0, pad)
        })
        layout.addView(Button(this).apply {
            text = "Go to home screen"
            setOnClickListener { goHome() }
        })
        setContentView(layout)
    }

    private fun goHome() {
        startActivity(
            Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        finish()
    }

    @Deprecated("Back goes home rather than back into the blocked app")
    override fun onBackPressed() = goHome()
}
