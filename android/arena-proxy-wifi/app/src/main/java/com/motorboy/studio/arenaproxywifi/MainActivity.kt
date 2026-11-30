package com.motorboy.studio.arenaproxywifi

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.ui.graphics.Color
import com.motorboy.studio.arenaproxywifi.ui.MainScreen

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val scheme = darkColorScheme(
            primary = Color(0xFF3DDC97),
            onPrimary = Color(0xFF0A1410),
            background = Color(0xFF0E1512),
            surface = Color(0xFF16211C),
            onBackground = Color.White,
            onSurface = Color.White,
            error = Color(0xFFE85D75),
        )
        setContent {
            MaterialTheme(colorScheme = scheme) { MainScreen() }
        }
    }
}
