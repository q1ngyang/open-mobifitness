package org.openmobifitness.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import org.openmobifitness.app.R
import org.openmobifitness.app.ble.LinkState
import org.openmobifitness.app.ble.ResistancePhase
import org.openmobifitness.app.service.WorkoutService
import org.openmobifitness.core.Machine

internal fun resistanceStatusResource(phase: ResistancePhase) = when(phase) {
    ResistancePhase.SENDING -> R.string.control_sending
    ResistancePhase.AWAITING_FEEDBACK -> R.string.control_pending
    ResistancePhase.UNCONFIRMED -> R.string.control_unconfirmed
    ResistancePhase.MATCHED -> R.string.control_reading_matches
    ResistancePhase.SENT -> R.string.control_write_only
    ResistancePhase.FAILED -> R.string.control_send_failed
}

/** Shared wording and severity for the connection page and training controls. */
@Composable internal fun ResistanceStatus(link: LinkState, queuedTarget: Double? = null, reveal: Boolean = false) {
    val phase = if(queuedTarget != null) ResistancePhase.SENDING else link.resistanceControl?.phase ?: return
    val target = queuedTarget ?: link.resistanceControl?.target
    val colors = MaterialTheme.colorScheme
    val (background, ink) = when (phase) {
        ResistancePhase.FAILED -> colors.errorContainer to colors.onErrorContainer
        ResistancePhase.UNCONFIRMED -> colors.tertiaryContainer to colors.onTertiaryContainer
        ResistancePhase.AWAITING_FEEDBACK, ResistancePhase.SENDING -> colors.secondaryContainer to colors.onSecondaryContainer
        else -> colors.surfaceVariant to colors.onSurfaceVariant
    }
    val requester = remember { BringIntoViewRequester() }
    val window = LocalConfiguration.current
    if (reveal && phase != ResistancePhase.MATCHED) {
        // Request only the minimum scroll needed for the message, once per command or resize.
        LaunchedEffect(target, window.screenWidthDp, window.screenHeightDp) {
            withFrameNanos { }
            requester.bringIntoView()
        }
    }
    Text(stringResource(resistanceStatusResource(phase), WorkoutService.number(target)),
        Modifier.bringIntoViewRequester(requester).testTag("resistance-status").semantics { liveRegion = LiveRegionMode.Polite }
            .fillMaxWidth().padding(vertical=6.dp).background(background,MaterialTheme.shapes.small)
            .padding(horizontal=10.dp,vertical=8.dp),
        style=MaterialTheme.typography.labelLarge, color=ink)
    if(phase==ResistancePhase.UNCONFIRMED) Text(
        stringResource(if(link.machine in setOf(Machine.BIKE,Machine.ELLIPTICAL)) R.string.control_pedal_hint else R.string.control_no_feedback),
        style=MaterialTheme.typography.labelSmall, color=MaterialTheme.colorScheme.onSurfaceVariant)
}
