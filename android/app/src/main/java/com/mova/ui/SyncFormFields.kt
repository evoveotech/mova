package com.mova.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp

/**
 * Shared form pieces for every MOVA account sign-in surface (Settings →
 * "Account & sync", the onboarding Account step, the OAuth section). Extracted
 * from `SyncAccountScreen` so the onboarding step — like iOS's `AccountStep`
 * mirroring `HostedSyncView` — doesn't fork the field chrome.
 */

/** Rounded field matching [SelfHostedPushScreen]'s PushTextField language. */
@Composable
internal fun SyncField(
    value: String,
    onValueChange: (String) -> Unit,
    label: String,
    secret: Boolean = false,
    keyboardType: KeyboardType = KeyboardType.Text,
) {
    OutlinedTextField(
        value = value,
        onValueChange = onValueChange,
        label = { Text(label, style = MovaType.footnote) },
        singleLine = true,
        visualTransformation = if (secret) PasswordVisualTransformation() else androidx.compose.ui.text.input.VisualTransformation.None,
        keyboardOptions = KeyboardOptions(keyboardType = keyboardType),
        modifier = Modifier.fillMaxWidth(),
        shape = androidx.compose.foundation.shape.RoundedCornerShape(12.dp),
        colors = OutlinedTextFieldDefaults.colors(
            focusedBorderColor = Palette.accent,
            unfocusedBorderColor = Palette.hairline,
            focusedTextColor = Palette.textPrimary,
            unfocusedTextColor = Palette.textPrimary,
            focusedLabelColor = Palette.accent,
            unfocusedLabelColor = Palette.textTertiary,
            cursorColor = Palette.accent,
        ),
    )
}

/** Clickwrap consent row — mirrors the Terms-gate checkboxes and the iOS
 *  `AttestRow`. The consents are what the server's register endpoint requires
 *  (age, terms version, privacy version); the OAuth lane combines them into a
 *  single row so the provider button isn't buried under three checkboxes. */
@Composable
internal fun AttestRow(text: String, checked: Boolean, onToggle: () -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Checkbox(
            checked = checked,
            onCheckedChange = { onToggle() },
            colors = CheckboxDefaults.colors(
                checkedColor = Palette.accent,
                uncheckedColor = Palette.textTertiary,
                checkmarkColor = Palette.surfaceBase,
            ),
        )
        Text(text, style = MovaType.footnote, color = Palette.textSecondary)
    }
}
