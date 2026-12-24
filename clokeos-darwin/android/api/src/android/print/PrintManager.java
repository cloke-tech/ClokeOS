// ClokeOS: Drucken gibt es für Android-Apps nicht; ohne diese Klassen bräche die App beim Druckbefehl ab
package android.print;

import android.app.Activity;
import android.widget.Toast;

public class PrintManager {
	public PrintJob print(String name, PrintDocumentAdapter adapter, PrintAttributes attributes) {
		if (Activity.clokeosCurrent != null)
			Toast.makeText(Activity.clokeosCurrent, "Printing is not available", Toast.LENGTH_LONG).show();
		return new PrintJob();
	}
}
