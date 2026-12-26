package com.ammarabdulaziz.silt

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import kotlinx.coroutines.CompletableDeferred

class MainActivity : ComponentActivity() {
    private val m: Model by viewModels()
    private var waiting: CompletableDeferred<Int>? = null
    private val outside = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { waiting?.complete(it.resultCode); waiting = null }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        m.launch = { i: Intent -> val w = CompletableDeferred<Int>(); waiting?.complete(RESULT_CANCELED); outside.launch(i); waiting = w; w.await() }
        setContent { Silt(m) }
    }
    override fun onResume() { super.onResume(); m.wake() }
    override fun onDestroy() { super.onDestroy(); waiting?.complete(RESULT_CANCELED) }
}
