package com.artifact.powerplan

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.StateListDrawable
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

object Palette {
    const val INK = 0xFF12100E.toInt()
    const val SURFACE = 0xFF211C17.toInt()
    const val RAISED = 0xFF30281F.toInt()
    const val LINE = 0xFF4A3F32.toInt()
    const val TEXT = 0xFFF7F1E8.toInt()
    const val MUTED = 0xFFBDB1A2.toInt()
    const val AMBER = 0xFFFFB84D.toInt()
    const val GOOD = 0xFF8FD694.toInt()
    const val BAD = 0xFFFF9068.toInt()
}

/**
 * Sizes and parts. One unit is 1/360 of the short side of the window, so the layout fills the Rotate's
 * 720 x 720 screen exactly whatever the density setting is, and simply grows on anything larger.
 */
class Kit(val context: Context, private val unit: Float) {
    val medium: Typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)

    fun px(units: Number): Int = (units.toFloat() * unit).roundToInt()
    fun size(units: Number): Float = units.toFloat() * unit

    fun text(value: CharSequence, size: Number, color: Int = Palette.TEXT, bold: Boolean = false) =
        TextView(context).apply {
            text = value
            setTextSize(TypedValue.COMPLEX_UNIT_PX, size(size))
            setTextColor(color)
            if (bold) typeface = medium
            fontFeatureSettings = "tnum"
            setLineSpacing(0f, 1.12f)
            includeFontPadding = false
        }

    fun column(padding: Number = 0) = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(px(padding), px(padding), px(padding), px(padding))
    }

    fun line() = LinearLayout(context).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
    }

    fun place(
        width: Int = ViewGroup.LayoutParams.MATCH_PARENT,
        height: Int = ViewGroup.LayoutParams.WRAP_CONTENT,
        weight: Float = 0f, top: Number = 0, left: Number = 0, right: Number = 0, bottom: Number = 0,
    ) = LinearLayout.LayoutParams(width, height, weight).apply {
        setMargins(px(left), px(top), px(right), px(bottom))
    }

    /** A plate that shows clearly, from arm's length, when the D-pad is on it. */
    fun plate(fill: Int, focusedFill: Int = Palette.RAISED, ring: Int = Palette.AMBER): Drawable {
        fun shape(color: Int, stroke: Int?) = GradientDrawable().apply {
            cornerRadius = size(10)
            setColor(color)
            if (stroke != null) setStroke(px(3), stroke)
        }
        return StateListDrawable().apply {
            addState(intArrayOf(android.R.attr.state_focused), shape(focusedFill, ring))
            addState(intArrayOf(android.R.attr.state_pressed), shape(focusedFill, null))
            addState(intArrayOf(), shape(fill, null))
        }
    }

    fun button(label: String, primary: Boolean = true, action: () -> Unit) =
        text(label, 16, if (primary) Palette.INK else Palette.TEXT, bold = true).apply {
            gravity = Gravity.CENTER
            minHeight = px(46)
            setPadding(px(12), px(6), px(12), px(6))
            background = if (primary) plate(Palette.AMBER, 0xFFFFD08A.toInt(), Palette.TEXT) else plate(Palette.SURFACE)
            isFocusable = true
            isClickable = true
            setOnClickListener { action() }
        }

    /** A quiet way back for touch, for when the buttons are out of reach under a closed screen. */
    fun backLink(action: () -> Unit) = text("Back", 14, Palette.MUTED, bold = true).apply {
        gravity = Gravity.CENTER
        minWidth = px(56)
        minHeight = px(34)
        background = plate(Palette.SURFACE)
        isClickable = true
        isFocusable = false
        setOnClickListener { action() }
    }

    /** A full-width row: a title, an optional line under it, and something on the right. */
    fun row(title: String, detail: String? = null, end: View? = null, action: (() -> Unit)? = null): LinearLayout =
        line().apply {
            minimumHeight = px(50)
            setPadding(px(12), px(7), px(12), px(7))
            background = plate(Palette.SURFACE)
            val words = column()
            words.addView(text(title, 16, bold = true))
            if (detail != null) words.addView(text(detail, 13, Palette.MUTED), place(top = 2))
            addView(words, place(width = 0, weight = 1f))
            if (end != null) addView(end, place(width = ViewGroup.LayoutParams.WRAP_CONTENT, left = 8))
            if (action != null) {
                isFocusable = true
                isClickable = true
                setOnClickListener { action() }
            }
        }

    fun scroll(content: View) = ScrollView(context).apply {
        isFillViewport = true
        isFocusable = false
        isVerticalFadingEdgeEnabled = true
        setFadingEdgeLength(px(26))
        scrollBarStyle = View.SCROLLBARS_OUTSIDE_OVERLAY
        addView(content)
    }
}

@SuppressLint("ViewConstructor")
class Toggle(private val kit: Kit) : View(kit.context) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    var on = false
        set(value) {
            field = value
            invalidate()
        }

    override fun onMeasure(widthSpec: Int, heightSpec: Int) = setMeasuredDimension(kit.px(46), kit.px(26))

    override fun onDraw(canvas: Canvas) {
        val radius = height / 2f
        paint.color = if (on) Palette.AMBER else Palette.LINE
        canvas.drawRoundRect(0f, 0f, width.toFloat(), height.toFloat(), radius, radius, paint)
        paint.color = if (on) Palette.INK else Palette.MUTED
        canvas.drawCircle(if (on) width - radius else radius, radius, radius - kit.size(4), paint)
    }
}

/** Charge left, as a ring with its number in the middle. */
@SuppressLint("ViewConstructor")
class Dial(private val kit: Kit) : View(kit.context) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val area = RectF()
    private var percent = 0
    private var caption = ""
    private var active = true

    fun show(percent: Int, caption: String, active: Boolean) {
        this.percent = percent
        this.caption = caption
        this.active = active
        contentDescription = "Battery $percent percent, $caption"
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        val stroke = kit.size(12)
        val side = min(width, height) - stroke
        val left = (width - side) / 2f
        val top = (height - side) / 2f
        area.set(left, top, left + side, top + side)
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = stroke
        paint.strokeCap = Paint.Cap.ROUND
        paint.color = Palette.RAISED
        canvas.drawArc(area, 135f, 270f, false, paint)
        paint.color = when {
            !active -> Palette.MUTED
            percent <= 15 -> Palette.BAD
            else -> Palette.AMBER
        }
        if (percent > 0) canvas.drawArc(area, 135f, 270f * min(percent, 100) / 100f, false, paint)

        paint.style = Paint.Style.FILL
        paint.textAlign = Paint.Align.CENTER
        paint.typeface = kit.medium
        paint.color = Palette.TEXT
        paint.textSize = kit.size(46)
        canvas.drawText("$percent%", width / 2f, height / 2f + kit.size(12), paint)
        paint.typeface = Typeface.DEFAULT
        paint.color = Palette.MUTED
        paint.textSize = kit.size(14)
        canvas.drawText(caption, width / 2f, height / 2f + kit.size(34), paint)
    }
}

/** One profile's result: its name, a bar for hours of play, and whether the game stayed smooth. */
@SuppressLint("ViewConstructor")
class ResultBar(private val kit: Kit) : View(kit.context) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private var reading: Reading? = null
    private var longest = 1f
    private var best = false
    private var smooth = true

    fun show(reading: Reading, longest: Float, best: Boolean, smooth: Boolean) {
        this.reading = reading
        this.longest = max(longest, 0.1f)
        this.best = best
        this.smooth = smooth
        contentDescription = "${Names.profile(reading.profile)}: ${reading.hours} hours, ${reading.milliamps} milliamps" +
            (if (best) ", best" else "") + (if (smooth) "" else ", drops frames")
        invalidate()
    }

    override fun onMeasure(widthSpec: Int, heightSpec: Int) =
        setMeasuredDimension(MeasureSpec.getSize(widthSpec), kit.px(36))

    override fun onDraw(canvas: Canvas) {
        val value = reading ?: return
        val middle = height / 2f
        val baseline = middle + kit.size(5.5)
        paint.textSize = kit.size(15)
        paint.typeface = if (best) kit.medium else Typeface.DEFAULT
        paint.color = if (best) Palette.TEXT else Palette.MUTED
        paint.textAlign = Paint.Align.LEFT
        canvas.drawText(Names.profile(value.profile), 0f, baseline, paint)
        paint.textAlign = Paint.Align.RIGHT
        paint.color = Palette.TEXT
        canvas.drawText("${value.hours} h", width.toFloat(), baseline, paint)

        val start = kit.size(68)
        val end = width - kit.size(52)
        val reach = start + (end - start) * (value.hours / longest)
        paint.color = if (best) Palette.AMBER else Palette.LINE
        canvas.drawRoundRect(start, middle - kit.size(11), reach, middle + kit.size(11), kit.size(5), kit.size(5), paint)
        paint.textAlign = Paint.Align.LEFT
        paint.textSize = kit.size(13)
        paint.color = if (best) Palette.INK else Palette.TEXT
        val note = when {
            !smooth -> "Drops frames"
            best -> "Best, full speed"
            else -> "${value.milliamps} mA"
        }
        canvas.drawText(note, start + kit.size(8), middle + kit.size(4.8), paint)
    }
}
