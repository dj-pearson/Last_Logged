package com.pearsonmedia.lastlogged.ui

import android.graphics.Bitmap
import android.graphics.Canvas
import android.view.View
import com.google.android.apps.common.testing.accessibility.framework.AccessibilityCheckPreset
import com.google.android.apps.common.testing.accessibility.framework.AccessibilityCheckResult.AccessibilityCheckResultType
import com.google.android.apps.common.testing.accessibility.framework.Parameters
import com.google.android.apps.common.testing.accessibility.framework.uielement.AccessibilityHierarchyAndroid
import com.google.android.apps.common.testing.accessibility.framework.uielement.ViewHierarchyElement
import com.google.android.apps.common.testing.accessibility.framework.utils.contrast.BitmapImage
import org.robolectric.shadows.ShadowBuild
import java.util.Locale

/**
 * Google's Accessibility Test Framework on a drawn view. Compose's own enableAccessibilityChecks
 * passes everything on Robolectric: it takes no picture, and the framework skips Compose content
 * when it sees Robolectric's fingerprint.
 */
fun accessibilityProblems(root: View): List<String> {
    ShadowBuild.setFingerprint("google/test/device:15")
    val picture = Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888)
    root.draw(Canvas(picture))
    val hierarchy = AccessibilityHierarchyAndroid.newBuilder(root).build()
    val parameters = Parameters().apply { putScreenCapture(BitmapImage(picture)) }
    return AccessibilityCheckPreset.getAccessibilityHierarchyChecksForPreset(AccessibilityCheckPreset.LATEST)
        .flatMap { it.runCheckOnHierarchy(hierarchy, null, parameters) }
        .filter { it.type == AccessibilityCheckResultType.ERROR || it.type == AccessibilityCheckResultType.WARNING }
        // WCAG exempts disabled controls, and a line that's scrolled half out of view can't be measured.
        .filterNot { it.element.isDisabled() || (it.element?.boundsInScreen?.height ?: 0) < 10 }
        .map { result ->
            val element = result.element
            "${result.sourceCheckClass.simpleName} ${result.type} on '${element?.text ?: element?.contentDescription}' " +
                "${element?.boundsInScreen}: ${result.getMessage(Locale.US)}"
        }
}

private tailrec fun ViewHierarchyElement?.isDisabled(): Boolean =
    if (this == null) false else if (isEnabled == false) true else parentView.isDisabled()
