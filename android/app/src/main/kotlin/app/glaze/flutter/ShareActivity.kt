package app.glaze.flutter

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/// Takes the files of "Share" and "Open with", and brings the app up for them.
///
/// Android opens this one inside the other app's task. MainActivity must not
/// open there: with the app running already, that would be a second one on the
/// same database.
class ShareActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val uris = SharedFiles.urisOf(intent)
        // Coming back to it later must not bring the same files in again.
        val isReturning = savedInstanceState != null ||
            intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (uris.isEmpty() || isReturning) {
            finish()
            return
        }
        SharedFiles.receive(this, uris) { finish() }
        startActivity(
            Intent(this, MainActivity::class.java)
                .setAction(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
    }
}
