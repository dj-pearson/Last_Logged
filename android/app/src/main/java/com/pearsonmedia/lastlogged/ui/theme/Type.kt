package com.pearsonmedia.lastlogged.ui.theme

import androidx.compose.material3.Typography
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import com.pearsonmedia.lastlogged.R

// The same pair as lastlogged.com. Both are under the SIL Open Font License, which the
// licenses screen reproduces.
private val Gabarito = FontFamily(
    Font(R.font.gabarito_semibold, FontWeight.SemiBold),
    Font(R.font.gabarito_bold, FontWeight.Bold)
)

private val Atkinson = FontFamily(
    Font(R.font.atkinson_regular, FontWeight.Normal),
    Font(R.font.atkinson_medium, FontWeight.Medium),
    Font(R.font.atkinson_semibold, FontWeight.SemiBold),
    Font(R.font.atkinson_bold, FontWeight.Bold)
)

internal val LastLoggedTypography: Typography = Typography().run {
    fun TextStyle.display() = copy(fontFamily = Gabarito, fontWeight = FontWeight.SemiBold)
    fun TextStyle.text(weight: FontWeight? = null) =
        // Material's tracking is tuned for Roboto; Atkinson is already open.
        copy(fontFamily = Atkinson, fontWeight = weight ?: fontWeight, letterSpacing = 0.sp)
    copy(
        displayLarge = displayLarge.display(),
        displayMedium = displayMedium.display(),
        displaySmall = displaySmall.display(),
        headlineLarge = headlineLarge.display(),
        headlineMedium = headlineMedium.display(),
        headlineSmall = headlineSmall.display(),
        titleLarge = titleLarge.display(),
        titleMedium = titleMedium.text(FontWeight.SemiBold),
        titleSmall = titleSmall.text(FontWeight.SemiBold),
        bodyLarge = bodyLarge.text(),
        bodyMedium = bodyMedium.text(),
        bodySmall = bodySmall.text(),
        labelLarge = labelLarge.text(FontWeight.SemiBold),
        labelMedium = labelMedium.text(FontWeight.Medium),
        labelSmall = labelSmall.text(FontWeight.Medium)
    )
}
