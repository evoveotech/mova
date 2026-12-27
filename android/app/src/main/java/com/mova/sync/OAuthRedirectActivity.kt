package com.mova.sync

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import com.mova.ui.MainActivity

/**
 * Receives the `com.googleusercontent.apps.<id>:/oauth2callback` redirect at
 * the end of the Google sign-in Custom Tab — the Android counterpart of the
 * callbackURLScheme the iOS `ASWebAuthenticationSession` intercepts itself.
 *
 * The intent-filter scheme is build-generated from `MOVA_GOOGLE_CLIENT_ID`
 * (see `googleOAuthScheme` in build.gradle.kts), so a build with no client ID
 * registered can never intercept a foreign scheme.
 *
 * Delivers the URI to [GoogleSignInCoordinator]'s pending flow BEFORE bringing
 * the app back forward — that ordering is what makes `onHostResumed` safe to
 * treat "resumed without delivery" as a user cancel.
 */
class OAuthRedirectActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        GoogleSignInCoordinator.deliver(intent?.data)
        // Return to the task the Custom Tab was launched from.
        startActivity(
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
        )
        finish()
    }
}
