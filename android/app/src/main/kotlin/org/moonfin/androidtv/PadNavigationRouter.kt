package org.moonfin.androidtv

import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent

/**
 * Decides whether a controller may drive the UI, and turns its stick and hat
 * into directions. Pad buttons already reach Flutter as key events, so only
 * the motion has to be read here.
 */
internal class PadNavigationRouter(
    private val onNavigate: (axis: String, direction: String) -> Unit,
) {
    // Off until Dart says otherwise, matching the preference default, so a pad
    // can't drive the UI in the moments before the flag arrives.
    private var enabled = false
    private var navX = 0
    private var navY = 0

    fun setEnabled(value: Boolean) {
        enabled = value
        // Stick moves go untracked while off, so the first one after turning
        // back on has to read as a change.
        navX = 0
        navY = 0
    }

    /**
     * True when this key is a pad button driving the UI while the user has
     * turned that off. Only the codes Android reserves for pad buttons count,
     * so a remote can't be caught by it whatever it reports itself as, and a
     * pad's d-pad keeps working like any other d-pad.
     */
    fun blocks(event: KeyEvent): Boolean =
        !enabled && KeyEvent.isGamepadButton(event.keyCode)

    // A DualSense or Xbox pad reports its d-pad as a hat. The gamepads plugin
    // consumes every pad motion event, so Android never turns the hat into
    // d-pad keys and it has to be read here.
    fun onMotionEvent(event: MotionEvent) {
        if (!enabled || !isJoystickMove(event)) return
        val x = axisDirection(event, MotionEvent.AXIS_HAT_X, MotionEvent.AXIS_X)
        if (x != navX) {
            navX = x
            onNavigate("h", directionName(x, "left", "right"))
        }
        val y = axisDirection(event, MotionEvent.AXIS_HAT_Y, MotionEvent.AXIS_Y)
        if (y != navY) {
            navY = y
            onNavigate("v", directionName(y, "up", "down"))
        }
    }

    private fun directionName(value: Int, negative: String, positive: String): String =
        when (value) {
            -1 -> negative
            1 -> positive
            else -> "none"
        }

    private fun isJoystickMove(event: MotionEvent): Boolean =
        event.source and InputDevice.SOURCE_JOYSTICK == InputDevice.SOURCE_JOYSTICK &&
            event.action == MotionEvent.ACTION_MOVE

    private fun axisDirection(event: MotionEvent, hatAxis: Int, stickAxis: Int): Int =
        direction(event.getAxisValue(hatAxis)).takeIf { it != 0 }
            ?: direction(event.getAxisValue(stickAxis))

    private fun direction(value: Float): Int = when {
        value <= -AXIS_PRESS_THRESHOLD -> -1
        value >= AXIS_PRESS_THRESHOLD -> 1
        else -> 0
    }

    private companion object {
        const val AXIS_PRESS_THRESHOLD = 0.5f
    }
}
