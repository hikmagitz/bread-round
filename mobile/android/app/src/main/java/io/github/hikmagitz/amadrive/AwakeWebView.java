package io.github.hikmagitz.amadrive;

import android.content.Context;
import android.util.AttributeSet;
import android.view.View;
import com.getcapacitor.CapacitorWebView;

/**
 * Android stops a hidden web page after about five minutes, even while a location service runs.
 * While the driver shares their position, this view does not tell the page that it is hidden, so the page keeps sending.
 */
public class AwakeWebView extends CapacitorWebView {

    private boolean awake;
    private int real = View.VISIBLE;

    public AwakeWebView(Context context, AttributeSet attrs) {
        super(context, attrs);
    }

    void setAwake(boolean on) {
        awake = on;
        super.onWindowVisibilityChanged(on ? View.VISIBLE : real);
    }

    @Override
    protected void onWindowVisibilityChanged(int visibility) {
        real = visibility;
        super.onWindowVisibilityChanged(awake ? View.VISIBLE : visibility);
    }
}
