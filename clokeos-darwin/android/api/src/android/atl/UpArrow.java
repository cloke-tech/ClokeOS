// ClokeOS: Pfeil "zurück" der Aktionsleiste
package android.atl;

import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.drawable.Drawable;

public class UpArrow extends Drawable {
	private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);

	public UpArrow(int color) {
		paint.setColor(color);
		paint.setStyle(Paint.Style.STROKE);
	}

	@Override
	public void draw(Canvas canvas) {
		float w = getBounds().width(), h = getBounds().height(), u = Math.min(w, h) / 24f;
		paint.setStrokeWidth(2 * u);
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
