package io.github.deivisan.deivicel;

import android.Manifest;
import android.animation.ObjectAnimator;
import android.animation.PropertyValuesHolder;
import android.annotation.SuppressLint;
import android.app.Activity;
import android.app.DownloadManager;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.Insets;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Environment;
import android.util.Log;
import android.view.View;
import android.view.Window;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.view.WindowManager;
import android.view.animation.AccelerateDecelerateInterpolator;
import android.webkit.ConsoleMessage;
import android.webkit.CookieManager;
import android.webkit.PermissionRequest;
import android.webkit.URLUtil;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.TextView;
import android.window.OnBackInvokedDispatcher;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/**
 * DeiviCel shell: thin Android WebView client for the local DSH Web backend.
 *
 * Design constraints (measured on rodin, Android 17 / WebView 160):
 * - pure framework Java (no Flutter/Kotlin/AndroidX): tiny APK, fast cold start;
 * - hardware acceleration stays on; no software layer;
 * - asks the display for its highest refresh rate (120 Hz on rodin) and votes
 *   the WebView into a high frame-rate bucket on API 35+;
 * - edge-to-edge insets are passed to DSH Web through CSS variables;
 * - auth bootstrap is a one-line URL file written by the host service into
 *   the app's private files dir; the WebView keeps the long-lived dsh-auth
 *   cookie afterwards and re-reads the file only on 401.
 */
public class MainActivity extends Activity {
    private static final String TAG = "DeiviCel";
    private static final String METRICS_TAG = "DeiviCelMetrics";
    private static final String URL_FILE = "dsh-web.url";
    private static final int REQ_MEDIA = 1001;
    private static final int REQ_FILE = 1002;

    private FrameLayout root;
    private WebView webView;
    private View splash;
    private TextView splashStatus;
    private Button retryButton;
    private View splashLogo;
    private ObjectAnimator logoPulse;

    private String phoneCss = "";
    private String phoneJs = "";
    private String backJs = "";
    private String visualCss = "";
    private String visualJs = "";

    private String backendBase;
    private String tokenUrl;
    private String lastTriedTokenUrl;
    private boolean pageHadError;
    private boolean pageReady;
    private boolean splashVisible = true;
    private int rendererCrashCount;

    private float insetTopDp;
    private float insetBottomDp;
    private float insetLeftDp;
    private float insetRightDp;
    private boolean haveInsets;

    private ValueCallback<Uri[]> pendingFileCallback;
    private PermissionRequest pendingPermissionRequest;
    private String[] pendingPermissionResources;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        configureWindow();
        setContentView(R.layout.activity_main);
        if (Build.VERSION.SDK_INT >= 30) {
            WindowInsetsController controller = getWindow().getInsetsController();
            if (controller != null) {
                controller.setSystemBarsAppearance(0,
                        WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS
                                | WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS);
            }
        }

        root = findViewById(R.id.root);
        webView = findViewById(R.id.webview);
        splash = findViewById(R.id.splash);
        splashStatus = findViewById(R.id.splash_status);
        retryButton = findViewById(R.id.retry_button);
        splashLogo = findViewById(R.id.splash_logo);

        loadAssets();
        setupSplash();
        setupWebView();

        root.setOnApplyWindowInsetsListener((v, insets) -> {
            updateInsets(insets);
            return insets;
        });
        root.requestApplyInsets();

        applyMaxRefreshRate();

        if (Build.VERSION.SDK_INT >= 33) {
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
                    OnBackInvokedDispatcher.PRIORITY_DEFAULT, this::handleBack);
        }

        retryButton.setOnClickListener(v -> startConnect());
        startConnect();
    }

    private void configureWindow() {
        Window window = getWindow();
        if (Build.VERSION.SDK_INT >= 30) {
            window.setDecorFitsSystemWindows(false);
        }
        if (Build.VERSION.SDK_INT >= 28) {
            WindowManager.LayoutParams lp = window.getAttributes();
            lp.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
            window.setAttributes(lp);
        }
        window.setStatusBarColor(Color.TRANSPARENT);
        window.setNavigationBarColor(Color.TRANSPARENT);
        if (Build.VERSION.SDK_INT >= 29) {
            window.setNavigationBarContrastEnforced(false);
        }
    }

    private void loadAssets() {
        phoneCss = readAsset("web/dsh_web_phone.css");
        phoneJs = readAsset("web/dsh_web_phone.js");
        backJs = readAsset("web/dsh_web_back.js");
        visualCss = readAsset("web/visual.css");
        visualJs = readAsset("web/visual.js");
    }

    private String readAsset(String name) {
        try (InputStream in = getAssets().open(name)) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            int n;
            while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
            return out.toString(StandardCharsets.UTF_8.name());
        } catch (Exception e) {
            Log.w(TAG, "asset missing: " + name, e);
            return "";
        }
    }

    private void setupSplash() {
        splashLogo.setLayerType(View.LAYER_TYPE_HARDWARE, null);
        logoPulse = ObjectAnimator.ofPropertyValuesHolder(splashLogo,
                PropertyValuesHolder.ofFloat(View.ALPHA, 0.55f, 1f),
                PropertyValuesHolder.ofFloat(View.SCALE_X, 0.97f, 1.03f),
                PropertyValuesHolder.ofFloat(View.SCALE_Y, 0.97f, 1.03f));
        logoPulse.setDuration(1100);
        logoPulse.setRepeatMode(ObjectAnimator.REVERSE);
        logoPulse.setRepeatCount(ObjectAnimator.INFINITE);
        logoPulse.setInterpolator(new AccelerateDecelerateInterpolator());
        logoPulse.start();
    }

    private void startPulse() {
        if (logoPulse != null && !logoPulse.isStarted()) {
            splashLogo.setLayerType(View.LAYER_TYPE_HARDWARE, null);
            logoPulse.start();
        }
    }

    private void stopPulse() {
        if (logoPulse != null) {
            logoPulse.cancel();
            if (splashLogo != null) splashLogo.setLayerType(View.LAYER_TYPE_NONE, null);
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private void setupWebView() {
        webView.setBackgroundColor(getColor(R.color.bg));
        WebView.setWebContentsDebuggingEnabled(BuildConfig.DEBUG);

        WebSettings s = webView.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setDatabaseEnabled(true);
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(false);
        s.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        s.setSafeBrowsingEnabled(true);
        s.setMediaPlaybackRequiresUserGesture(false);
        s.setJavaScriptCanOpenWindowsAutomatically(false);
        s.setSupportMultipleWindows(false);
        s.setSupportZoom(false);
        s.setBuiltInZoomControls(false);
        s.setDisplayZoomControls(false);
        s.setTextZoom(100);
        s.setUseWideViewPort(true);
        s.setLoadWithOverviewMode(true);
        s.setCacheMode(WebSettings.LOAD_DEFAULT);
        s.setOffscreenPreRaster(false);
        s.setUserAgentString(s.getUserAgentString() + " DeiviCel/" + BuildConfig.VERSION_NAME);

        CookieManager cookies = CookieManager.getInstance();
        cookies.setAcceptCookie(true);
        cookies.setAcceptThirdPartyCookies(webView, false);

        if (Build.VERSION.SDK_INT >= 26) {
            webView.setRendererPriorityPolicy(WebView.RENDERER_PRIORITY_IMPORTANT, false);
        }
        webView.setOverScrollMode(View.OVER_SCROLL_NEVER);
        webView.setVerticalScrollBarEnabled(false);
        webView.setHorizontalScrollBarEnabled(false);

        webView.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                return handleUrl(request.getUrl());
            }

            @Override
            public void onPageStarted(WebView view, String url, android.graphics.Bitmap favicon) {
                pageHadError = false;
            }

            @Override
            public void onPageFinished(WebView view, String url) {
                if (pageHadError) return;
                Uri uri = Uri.parse(url);
                if (backendBase != null && isBackendUri(uri)) {
                    pageReady = true;
                    hideSplash();
                    injectPage();
                    applyMaxRefreshRate();
                    int widthDp = Math.round(getResources().getConfiguration().screenWidthDp);
                    Log.i(TAG, "page ready at " + uri.getScheme() + "://" + uri.getAuthority()
                            + " widthDp=" + widthDp
                            + " display=" + getWindowManager().getDefaultDisplay().getDisplayId()
                            + " preferred=" + getWindow().getAttributes().preferredRefreshRate);
                }
            }

            @Override
            public void onReceivedHttpError(WebView view, WebResourceRequest request, WebResourceResponse errorResponse) {
                if (!request.isForMainFrame()) return;
                int code = errorResponse != null ? errorResponse.getStatusCode() : 0;
                if (code == 401) {
                    handleUnauthorized();
                } else if (code >= 400) {
                    pageHadError = true;
                    showSplashError("Backend respondeu HTTP " + code + ".");
                }
            }

            @Override
            public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
                if (!request.isForMainFrame()) return;
                pageHadError = true;
                CharSequence desc = error != null ? error.getDescription() : "";
                showSplashError("Falha ao conectar ao backend DSH" + (desc.length() > 0 ? " (" + desc + ")" : "") + ".");
            }

            @Override
            public boolean onRenderProcessGone(WebView view, android.webkit.RenderProcessGoneDetail detail) {
                Log.w(TAG, "WebView renderer gone, crashed=" + (detail != null && detail.didCrash()));
                if (isFinishing() || isDestroyed()) return true;
                if (++rendererCrashCount > 3) {
                    showSplashError("O WebView reiniciou várias vezes. Reabra o app.");
                    return true;
                }
                recreate();
                return true;
            }
        });

        webView.setWebChromeClient(new WebChromeClient() {
            @Override
            public void onPermissionRequest(PermissionRequest request) {
                requestWebPermissions(request);
            }

            @Override
            public boolean onShowFileChooser(WebView view, ValueCallback<Uri[]> filePathCallback,
                                             FileChooserParams params) {
                if (pendingFileCallback != null) {
                    pendingFileCallback.onReceiveValue(null);
                }
                pendingFileCallback = filePathCallback;
                Intent intent = new Intent(Intent.ACTION_GET_CONTENT);
                intent.addCategory(Intent.CATEGORY_OPENABLE);
                String[] accept = params != null ? params.getAcceptTypes() : null;
                String type = "*/*";
                if (accept != null && accept.length > 0 && accept[0] != null) {
                    String first = accept[0].split(",")[0].trim();
                    if (!first.isEmpty() && !first.startsWith(".")) type = first;
                    else if (first.startsWith(".")) {
                        // Extension-only accept: keep */* so the picker still opens.
                        type = "*/*";
                    }
                }
                intent.setType(type);
                if (params != null && params.getMode() == FileChooserParams.MODE_OPEN_MULTIPLE) {
                    intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);
                }
                try {
                    startActivityForResult(Intent.createChooser(intent, "Selecionar arquivo"), REQ_FILE);
                } catch (ActivityNotFoundException e) {
                    pendingFileCallback = null;
                    return false;
                }
                return true;
            }

            @Override
            public void onPermissionRequestCanceled(PermissionRequest request) {
                if (pendingPermissionRequest == request) {
                    pendingPermissionRequest = null;
                    pendingPermissionResources = null;
                }
            }

            @Override
            public boolean onConsoleMessage(ConsoleMessage message) {
                if (message == null) return false;
                if (message.message() != null && message.message().startsWith("DEIVICEL_")) {
                    Log.i(METRICS_TAG, message.message());
                }
                if (BuildConfig.DEBUG) {
                    Log.d(TAG, message.message() + " @" + message.lineNumber() + " " + message.sourceId());
                }
                return true;
            }
        });

        webView.setDownloadListener((url, userAgent, contentDisposition, mimeType, contentLength) -> {
            try {
                if (!(url.startsWith("http://") || url.startsWith("https://") || url.startsWith("blob:"))) return;
                if (url.startsWith("blob:")) {
                    evaluateJs("(function(){var a=document.createElement('a');a.href=" + JSONObject.quote(url)
                            + ";a.download='';document.body.appendChild(a);a.click();a.remove();})();");
                    return;
                }
                DownloadManager.Request request = new DownloadManager.Request(Uri.parse(url));
                request.addRequestHeader("User-Agent", userAgent);
                String cookie = CookieManager.getInstance().getCookie(url);
                if (cookie != null) request.addRequestHeader("Cookie", cookie);
                String name = URLUtil.guessFileName(url, contentDisposition, mimeType);
                request.setMimeType(mimeType);
                request.setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED);
                request.setDestinationInExternalPublicDir(Environment.DIRECTORY_DOWNLOADS, name);
                DownloadManager dm = (DownloadManager) getSystemService(DOWNLOAD_SERVICE);
                if (dm != null) dm.enqueue(request);
            } catch (Exception e) {
                Log.w(TAG, "download failed", e);
            }
        });
    }

    private boolean handleUrl(Uri uri) {
        if (uri == null) return true;
        String scheme = uri.getScheme();
        if (scheme == null) return true;
        scheme = scheme.toLowerCase(Locale.ROOT);
        if (scheme.equals("about") || scheme.equals("data") || scheme.equals("blob") || scheme.equals("javascript")) {
            return false;
        }
        if (scheme.equals("http") || scheme.equals("https")) {
            if (backendBase != null && isBackendUri(uri)) return false;
            openExternal(uri);
            return true;
        }
        openExternal(uri);
        return true;
    }

    private void openExternal(Uri uri) {
        try {
            Intent intent = new Intent(Intent.ACTION_VIEW, uri);
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(intent);
        } catch (ActivityNotFoundException e) {
            Log.w(TAG, "no app for " + uri);
        }
    }

    private boolean isBackendUri(Uri uri) {
        if (uri == null || backendBase == null) return false;
        Uri base = Uri.parse(backendBase);
        String scheme = uri.getScheme();
        String host = uri.getHost();
        if (scheme == null || host == null) return false;
        boolean sameScheme = scheme.equalsIgnoreCase(base.getScheme());
        boolean sameHost = host.equalsIgnoreCase(base.getHost())
                || (isLoopbackHost(host) && base.getHost() != null && isLoopbackHost(base.getHost()));
        int port = uri.getPort() > 0 ? uri.getPort() : ("https".equalsIgnoreCase(scheme) ? 443 : 80);
        int basePort = base.getPort() > 0 ? base.getPort() : ("https".equalsIgnoreCase(base.getScheme()) ? 443 : 80);
        return sameScheme && sameHost && port == basePort;
    }

    private static boolean isLoopbackHost(String host) {
        return "127.0.0.1".equals(host) || "localhost".equalsIgnoreCase(host) || "::1".equals(host) || "[::1]".equals(host);
    }

    private String readTokenUrl() {
        String raw = readUrlFile(new File(getFilesDir(), URL_FILE));
        if (raw == null) {
            File ext = getExternalFilesDir(null);
            if (ext != null) raw = readUrlFile(new File(ext, URL_FILE));
        }
        if (raw == null) return null;
        try {
            Uri uri = Uri.parse(raw);
            if (!"http".equalsIgnoreCase(uri.getScheme())) return null;
            if (uri.getHost() == null || !isLoopbackHost(uri.getHost())) return null;
            if (uri.getPort() <= 0) return null;
            return raw;
        } catch (Exception e) {
            return null;
        }
    }

    private String readUrlFile(File file) {
        if (file == null || !file.isFile()) return null;
        try (FileInputStream in = new FileInputStream(file)) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[1024];
            int n;
            while ((n = in.read(buf)) > 0 && out.size() < 8192) out.write(buf, 0, n);
            String raw = out.toString(StandardCharsets.UTF_8.name()).trim();
            int nl = raw.indexOf('\n');
            if (nl >= 0) raw = raw.substring(0, nl).trim();
            return raw.isEmpty() ? null : raw;
        } catch (Exception e) {
            return null;
        }
    }

    private void startConnect() {
        pageHadError = false;
        pageReady = false;
        showSplashLoading(getString(R.string.splash_connecting));
        String raw = readTokenUrl();
        if (raw == null) {
            showSplashError("Backend DSH indisponível: aguardando o serviço dsh-web gravar o token.");
            return;
        }
        Uri tokenUri = Uri.parse(raw);
        backendBase = tokenUri.getScheme() + "://" + tokenUri.getAuthority() + "/";
        tokenUrl = raw;
        lastTriedTokenUrl = null;
        String cookies = CookieManager.getInstance().getCookie(backendBase);
        if (cookies != null && cookies.contains("dsh-auth-")) {
            webView.loadUrl(backendBase);
        } else {
            lastTriedTokenUrl = raw;
            webView.loadUrl(raw);
        }
    }

    private void handleUnauthorized() {
        String fresh = readTokenUrl();
        if (fresh != null && !fresh.equals(lastTriedTokenUrl)) {
            lastTriedTokenUrl = fresh;
            tokenUrl = fresh;
            Uri tokenUri = Uri.parse(fresh);
            backendBase = tokenUri.getScheme() + "://" + tokenUri.getAuthority() + "/";
            pageHadError = false;
            showSplashLoading("Renovando sessão DSH…");
            webView.loadUrl(fresh);
        } else {
            pageHadError = true;
            showSplashError("Sessão DSH expirada ou token inválido. Reinicie o serviço dsh-web para gerar novo token.");
        }
    }

    private void showSplashLoading(String message) {
        splash.setVisibility(View.VISIBLE);
        splash.setAlpha(1f);
        splash.setLayerType(View.LAYER_TYPE_NONE, null);
        splashStatus.setText(message);
        retryButton.setVisibility(View.GONE);
        splashVisible = true;
        startPulse();
    }

    private void showSplashError(String message) {
        splash.animate().cancel();
        splash.setVisibility(View.VISIBLE);
        splash.setAlpha(1f);
        splash.setLayerType(View.LAYER_TYPE_NONE, null);
        splashStatus.setText(message);
        retryButton.setVisibility(View.VISIBLE);
        splashVisible = true;
        startPulse();
    }

    private void hideSplash() {
        if (!splashVisible) return;
        splashVisible = false;
        stopPulse();
        splash.setLayerType(View.LAYER_TYPE_HARDWARE, null);
        splash.animate()
                .alpha(0f)
                .setDuration(300)
                .setInterpolator(new AccelerateDecelerateInterpolator())
                .withEndAction(() -> {
                    splash.setVisibility(View.GONE);
                    splash.setAlpha(1f);
                    splash.setLayerType(View.LAYER_TYPE_NONE, null);
                })
                .start();
    }

    private void requestWebPermissions(PermissionRequest request) {
        if (request == null) return;
        String[] resources = request.getResources();
        if (resources == null) resources = new String[0];
        boolean needAudio = false;
        boolean needVideo = false;
        for (String resource : resources) {
            if (PermissionRequest.RESOURCE_AUDIO_CAPTURE.equals(resource)) needAudio = true;
            if (PermissionRequest.RESOURCE_VIDEO_CAPTURE.equals(resource)) needVideo = true;
        }
        List<String> missing = new ArrayList<>();
        if (needAudio && checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            missing.add(Manifest.permission.RECORD_AUDIO);
        }
        if (needVideo && checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            missing.add(Manifest.permission.CAMERA);
        }
        if (missing.isEmpty()) {
            request.grant(resources);
            return;
        }
        if (pendingPermissionRequest != null) pendingPermissionRequest.deny();
        pendingPermissionRequest = request;
        pendingPermissionResources = resources;
        requestPermissions(missing.toArray(new String[0]), REQ_MEDIA);
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        if (requestCode != REQ_MEDIA) return;
        PermissionRequest request = pendingPermissionRequest;
        String[] resources = pendingPermissionResources;
        pendingPermissionRequest = null;
        pendingPermissionResources = null;
        if (request == null) return;
        boolean ok = true;
        for (int result : grantResults) {
            if (result != PackageManager.PERMISSION_GRANTED) ok = false;
        }
        if (ok && resources != null) request.grant(resources);
        else request.deny();
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode != REQ_FILE) return;
        ValueCallback<Uri[]> callback = pendingFileCallback;
        pendingFileCallback = null;
        if (callback == null) return;
        Uri[] result = WebChromeClient.FileChooserParams.parseResult(resultCode, data);
        callback.onReceiveValue(result);
    }

    private void updateInsets(WindowInsets insets) {
        float density = getResources().getDisplayMetrics().density;
        if (density <= 0f) density = 1f;
        int topPx;
        int bottomPx;
        int leftPx;
        int rightPx;
        if (Build.VERSION.SDK_INT >= 30) {
            Insets bars = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
            Insets ime = insets.getInsets(WindowInsets.Type.ime());
            topPx = bars.top;
            leftPx = bars.left;
            rightPx = bars.right;
            bottomPx = Math.max(bars.bottom, ime.bottom);
        } else {
            topPx = insets.getSystemWindowInsetTop();
            bottomPx = Math.max(insets.getSystemWindowInsetBottom(), insets.getStableInsetBottom());
            leftPx = insets.getSystemWindowInsetLeft();
            rightPx = insets.getSystemWindowInsetRight();
        }
        float top = topPx / density;
        float bottom = bottomPx / density;
        float left = leftPx / density;
        float right = rightPx / density;
        if (haveInsets && Math.abs(top - insetTopDp) < 0.1f && Math.abs(bottom - insetBottomDp) < 0.1f
                && Math.abs(left - insetLeftDp) < 0.1f && Math.abs(right - insetRightDp) < 0.1f) {
            return;
        }
        insetTopDp = top;
        insetBottomDp = bottom;
        insetLeftDp = left;
        insetRightDp = right;
        haveInsets = true;
        if (pageReady) pushLayoutToPage();
    }

    private void applyMaxRefreshRate() {
        try {
            float maxRate = 0f;
            for (android.view.Display.Mode mode : getWindowManager().getDefaultDisplay().getSupportedModes()) {
                if (mode.getRefreshRate() > maxRate) maxRate = mode.getRefreshRate();
            }
            if (maxRate <= 0f) return;
            WindowManager.LayoutParams lp = getWindow().getAttributes();
            if (Math.abs(lp.preferredRefreshRate - maxRate) > 0.001f) {
                lp.preferredRefreshRate = maxRate;
                getWindow().setAttributes(lp);
            }
            if (Build.VERSION.SDK_INT >= 35 && webView != null) {
                webView.setRequestedFrameRate(maxRate);
            }
            Log.i(TAG, "refresh request display=" + getWindowManager().getDefaultDisplay().getDisplayId()
                    + " maxRate=" + maxRate
                    + " preferred=" + getWindow().getAttributes().preferredRefreshRate);
        } catch (Exception e) {
            Log.w(TAG, "refresh rate request failed", e);
        }
    }

    private void injectPage() {
        if (phoneCss.isEmpty() && phoneJs.isEmpty()) return;
        evaluateJs("(function(){var id='dsh-app-phone';if(document.getElementById(id))return;"
                + "var s=document.createElement('style');s.id=id;s.textContent=" + JSONObject.quote(phoneCss) + ";"
                + "document.head.appendChild(s);})();");
        evaluateJs(phoneJs);
        evaluateJs("(function(){var id='deivicel-visual';if(document.getElementById(id))return;"
                + "var s=document.createElement('style');s.id=id;s.textContent=" + JSONObject.quote(visualCss) + ";"
                + "document.head.appendChild(s);})();");
        evaluateJs(visualJs);
        pushLayoutToPage();
        evaluateJs(backJs);
    }

    private void pushLayoutToPage() {
        if (webView == null || !pageReady) return;
        String top = String.format(Locale.US, "%.1f", insetTopDp);
        String bottom = String.format(Locale.US, "%.1f", insetBottomDp);
        String left = String.format(Locale.US, "%.1f", insetLeftDp);
        String right = String.format(Locale.US, "%.1f", insetRightDp);
        // Room for the floating menu button (visual.css #deivicel-menu):
        // 12px left + 44px + 8px gap; bottom edge = insetTop + 8 + 44.
        String lead = "64px";
        String leadH = String.format(Locale.US, "%.1f", insetTopDp + 52f);
        String js = "(function(){var html=document.documentElement;if(!html)return;"
                + "var w=window.innerWidth||html.clientWidth||0;"
                + "var drawer=w<1024;"
                + "html.setAttribute('data-dsh-app-layout',drawer?'drawer':'desktop');"
                + "if(w<=760)html.setAttribute('data-dsh-app-compact','');else html.removeAttribute('data-dsh-app-compact');"
                + "function sheet(id,css){var s=document.getElementById(id);if(!s){if(!css)return;"
                + "s=document.createElement('style');s.id=id;document.head.appendChild(s);}if(s.textContent!==css)s.textContent=css;}"
                + "var root=document.getElementById('root');"
                + "var vars=':root{--dsh-app-inset-top:" + top + "px;--dsh-app-inset-bottom:" + bottom + "px;"
                + "--dsh-app-inset-left:" + left + "px;--dsh-app-inset-right:" + right + "px;"
                + "--dsh-app-lead:" + lead + ";--dsh-app-lead-h:" + leadH + "px;--dsh-app-status:" + top + "px;"
                + "--dsh-app-band:0px;--dsh-app-frame-bottom:" + bottom + "px;}';"
                + "sheet('dsh-app-insets', root ? vars + '#root{position:fixed!important;top:" + top + "px!important;"
                + "bottom:" + bottom + "px!important;left:" + left + "px!important;right:" + right + "px!important;"
                + "height:auto!important;min-height:0!important;margin:0!important}"
                + "html,body{overflow:hidden!important;overscroll-behavior:none!important}' : vars + 'body{padding-top:" + top + "px!important;padding-bottom:" + bottom + "px!important;box-sizing:border-box}');"
                + "})();";
        evaluateJs(js);
    }

    private void evaluateJs(String script) {
        if (webView == null || script == null || script.isEmpty()) return;
        webView.evaluateJavascript(script, null);
    }

    private void handleBack() {
        if (webView == null) {
            finish();
            return;
        }
        webView.evaluateJavascript("(window.__dshAppBack ? window.__dshAppBack() : 'none')", value -> {
            String result = value == null ? "none" : value.replace("\"", "");
            Log.i(TAG, "back step=" + result);
            if (result.isEmpty() || "none".equals(result) || "null".equals(result)) {
                finish();
            }
        });
    }

    @Override
    @SuppressWarnings("deprecation")
    public void onBackPressed() {
        handleBack();
    }

    @Override
    protected void onResume() {
        super.onResume();
        applyMaxRefreshRate();
        if (webView != null) webView.onResume();
    }

    @Override
    public void onConfigurationChanged(Configuration newConfig) {
        super.onConfigurationChanged(newConfig);
        applyMaxRefreshRate();
        if (pageReady) pushLayoutToPage();
    }

    @Override
    protected void onDestroy() {
        super.onDestroy();
        if (logoPulse != null) logoPulse.cancel();
        if (pendingPermissionRequest != null) {
            pendingPermissionRequest.deny();
            pendingPermissionRequest = null;
        }
        if (pendingFileCallback != null) {
            pendingFileCallback.onReceiveValue(null);
            pendingFileCallback = null;
        }
        if (webView != null) {
            webView.stopLoading();
            if (webView.getParent() instanceof android.view.ViewGroup) {
                ((android.view.ViewGroup) webView.getParent()).removeView(webView);
            }
            webView.destroy();
            webView = null;
        }
    }
}
