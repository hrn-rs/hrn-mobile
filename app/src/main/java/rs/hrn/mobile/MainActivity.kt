package rs.hrn.mobile

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.text.InputType
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowInsets
import android.util.Log
import android.view.inputmethod.EditorInfo
import android.webkit.ConsoleMessage
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import android.window.OnBackInvokedDispatcher
import com.google.zxing.integration.android.IntentIntegrator

class MainActivity : Activity() {
    private lateinit var root: FrameLayout
    private lateinit var web: WebView
    private lateinit var setup: LinearLayout
    private lateinit var status: TextView
    private lateinit var address: EditText
    private var target: PairTarget? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        root = FrameLayout(this).apply { setBackgroundColor(BG) }
        web = buildWebView()
        setup = buildSetup()
        root.addView(web, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
        root.addView(setup, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
        setContentView(root)
        applyInsets()
        registerBack()

        val fromIntent = intent?.dataString?.let { PairLink.parse(it) }
        val saved = prefs().getString(KEY_BASE, null)?.let { PairTarget(it) }
        when {
            fromIntent != null -> open(fromIntent)
            saved != null -> open(saved)
            else -> showSetup(null)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        intent.dataString?.let { PairLink.parse(it) }?.let { open(it) }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        val scan = IntentIntegrator.parseActivityResult(requestCode, resultCode, data)
        if (scan == null) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val text = scan.contents ?: return
        PairLink.parse(text)?.let { open(it) } ?: showSetup(getString(R.string.bad_qr))
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (!goBack()) {
            @Suppress("DEPRECATION")
            super.onBackPressed()
        }
    }

    private fun open(t: PairTarget) {
        target = t
        prefs().edit().putString(KEY_BASE, t.base).apply()
        address.setText(t.base)
        setup.visibility = View.GONE
        web.visibility = View.VISIBLE
        web.loadUrl(t.loadUrl)
    }

    private fun showSetup(message: String?) {
        status.text = message ?: getString(R.string.setup_hint)
        status.setTextColor(if (message == null) MUTED else ERROR)
        setup.visibility = View.VISIBLE
        web.visibility = View.GONE
    }

    private fun goBack(): Boolean {
        if (setup.visibility == View.VISIBLE && target != null) {
            setup.visibility = View.GONE
            web.visibility = View.VISIBLE
            return true
        }
        if (web.canGoBack()) {
            web.goBack()
            return true
        }
        return false
    }

    private fun registerBack() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            onBackInvokedDispatcher.registerOnBackInvokedCallback(
                OnBackInvokedDispatcher.PRIORITY_DEFAULT,
            ) { if (!goBack()) finish() }
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun buildWebView(): WebView = WebView(this).apply {
        setBackgroundColor(BG)
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = true
        settings.allowFileAccess = false
        settings.allowContentAccess = false
        webChromeClient = object : WebChromeClient() {
            override fun onConsoleMessage(msg: ConsoleMessage): Boolean {
                Log.i(TAG, "${msg.messageLevel()} ${msg.message()} (${msg.sourceId()}:${msg.lineNumber()})")
                return true
            }
        }
        webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val url = request.url.toString()
                if (target?.sameOrigin(url) == true) return false
                runCatching { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }
                return true
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame) {
                    showSetup(getString(R.string.unreachable, target?.base ?: "", error.description))
                }
            }
        }
    }

    private fun buildSetup(): LinearLayout {
        val pad = dp(24)
        val col = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(pad, pad, pad, pad)
            setBackgroundColor(BG)
        }
        col.addView(TextView(this).apply {
            text = getString(R.string.app_name)
            textSize = 26f
            setTextColor(FG)
            gravity = Gravity.CENTER
        })
        status = TextView(this).apply {
            textSize = 15f
            gravity = Gravity.CENTER
            setPadding(0, dp(12), 0, dp(24))
        }
        col.addView(status, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
        col.addView(button(R.string.scan, ACCENT, BG) { scan() }, wide())
        address = EditText(this).apply {
            hint = getString(R.string.address_hint)
            setHintTextColor(MUTED)
            setTextColor(FG)
            isSingleLine = true
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
            imeOptions = EditorInfo.IME_ACTION_GO
            setOnEditorActionListener { _, _, _ -> connectTyped(); true }
        }
        col.addView(address, wide().apply { topMargin = dp(28) })
        col.addView(button(R.string.connect, PANEL, FG) { connectTyped() }, wide().apply { topMargin = dp(8) })
        return col
    }

    private fun connectTyped() {
        PairLink.parse(address.text.toString())?.let { open(it) }
            ?: showSetup(getString(R.string.bad_address))
    }

    private fun scan() {
        IntentIntegrator(this)
            .setDesiredBarcodeFormats(IntentIntegrator.QR_CODE)
            .setPrompt(getString(R.string.scan_prompt))
            .setBeepEnabled(false)
            .setOrientationLocked(false)
            .initiateScan()
    }

    private fun button(label: Int, bg: Int, fg: Int, onClick: () -> Unit) = Button(this).apply {
        text = getString(label)
        isAllCaps = false
        textSize = 17f
        setTextColor(fg)
        setBackgroundColor(bg)
        minHeight = dp(52)
        setOnClickListener { onClick() }
    }

    // targetSdk 35+ always draws edge to edge, and adjustResize no longer moves content above the
    // keyboard, so the root pads itself by the bars and the IME.
    private fun applyInsets() {
        root.setOnApplyWindowInsetsListener { v, insets ->
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val bars = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
                val ime = insets.getInsets(WindowInsets.Type.ime())
                v.setPadding(bars.left, bars.top, bars.right, maxOf(bars.bottom, ime.bottom))
            } else {
                @Suppress("DEPRECATION")
                v.setPadding(
                    insets.systemWindowInsetLeft,
                    insets.systemWindowInsetTop,
                    insets.systemWindowInsetRight,
                    insets.systemWindowInsetBottom,
                )
            }
            insets
        }
    }

    private fun wide() = LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT)

    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()

    private fun prefs() = getSharedPreferences("hrn", MODE_PRIVATE)

    private companion object {
        const val KEY_BASE = "base"
        const val TAG = "hrn-web"
        val BG = Color.parseColor("#0B0D12")
        val PANEL = Color.parseColor("#1A1D27")
        val FG = Color.parseColor("#E6E8EF")
        val MUTED = Color.parseColor("#8A90A2")
        val ACCENT = Color.parseColor("#8B93E6")
        val ERROR = Color.parseColor("#E5737A")
    }
}
