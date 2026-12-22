package com.makasounder.mobile.app;

import com.makasounder.mobile.compat.Api;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.view.KeyEvent;

/** 耳机线控 / 蓝牙媒体键（对应 Windows 标准媒体键支持）。 */
public class MediaButtonReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent == null || !Intent.ACTION_MEDIA_BUTTON.equals(intent.getAction())) return;
        KeyEvent event = (KeyEvent) intent.getParcelableExtra(Intent.EXTRA_KEY_EVENT);
        if (event == null || event.getAction() != KeyEvent.ACTION_DOWN) return;
        PlayerEngine player = MakaApp.get(context).player;
        switch (event.getKeyCode()) {
            case Api.KEYCODE_MEDIA_PLAY_PAUSE:
            case Api.KEYCODE_MEDIA_PLAY:
            case Api.KEYCODE_MEDIA_PAUSE:
            case Api.KEYCODE_HEADSETHOOK:
                player.togglePlayPause();
                break;
            case Api.KEYCODE_MEDIA_NEXT:
            case Api.KEYCODE_MEDIA_FAST_FORWARD:
                player.playNextManual();
                break;
            case Api.KEYCODE_MEDIA_PREVIOUS:
            case Api.KEYCODE_MEDIA_REWIND:
                player.playPrev();
                break;
            case Api.KEYCODE_MEDIA_STOP:
                player.stopPlaybackInternal();
                break;
            default:
                break;
        }
    }
}
