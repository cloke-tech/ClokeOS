// ClokeOS: Zeichen der Aktionsleiste (gezeichnet, weil sie nicht in jeder Schrift stehen)
package android.atl;

import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.drawable.Drawable;

public class BarIcon extends Drawable {
	public static final int BACK = 0, MORE = 1, CLOSE = 2;
	private final int kind;
	private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);

	public BarIcon(int kind, int color) {
		this.kind = kind;
		paint.setColor(color);
		paint.setStyle(Paint.Style.STROKE);
	}

	@Override
	public void draw(Canvas canvas) {
		float w = getBounds().width(), h = getBounds().height(), u = Math.min(w, h) / 24f;
		paint.setStrokeWidth(2 * u);
		if (kind == MORE) {
			paint.setStrokeWidth(4 * u);
			for (int y = 6; y <= 18; y += 6)
				canvas.drawLine(10 * u, y * u, 14 * u, y * u, paint);
			return;
		}
		if (kind == CLOSE) {
			canvas.drawLine(6 * u, 6 * u, 18 * u, 18 * u, paint);
			canvas.drawLine(18 * u, 6 * u, 6 * u, 18 * u, paint);
			return;
		}
		canvas.drawLine(5 * u, 12 * u, 20 * u, 12 * u, paint);
		canvas.drawLine(5 * u, 12 * u, 12 * u, 5 * u, paint);
		canvas.drawLine(5 * u, 12 * u, 12 * u, 19 * u, paint);
	}

	@Override
	public int getIntrinsicWidth() {
		return 24;
	}

	@Override
	public int getIntrinsicHeight() {
		return 24;
	}
}
