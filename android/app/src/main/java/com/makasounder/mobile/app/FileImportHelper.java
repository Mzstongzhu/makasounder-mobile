package com.makasounder.mobile.app;

import android.content.ContentResolver;
import android.content.ContentUris;
import android.content.Context;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.provider.MediaStore;

import com.makasounder.mobile.core.Utilities;
import com.makasounder.mobile.compat.Api;
import com.makasounder.mobile.compat.Documents;

import java.io.File;
import java.util.ArrayList;
import java.util.List;

/** 文件导入：应用音乐目录、系统媒体库、SAF 文件夹树（兼容 Android 4.0+）。 */
public final class FileImportHelper {
    public static final class FoundFile {
        public String uri;
        public String name;
        public FoundFile(String uri, String name) { this.uri = uri; this.name = name; }
    }

    private FileImportHelper() {}

    /** 递归扫描目录中的音频文件，返回绝对路径。 */
    public static List<String> scanDirectory(File dir) {
        List<String> out = new ArrayList<String>();
        scanDirectoryRec(dir, out, 0);
        return out;
    }

    private static void scanDirectoryRec(File dir, List<String> out, int depth) {
        if (dir == null || depth > 12 || out.size() > 5000) return;
        File[] files = dir.listFiles();
        if (files == null) return;
        for (File f : files) {
            if (f.isDirectory()) scanDirectoryRec(f, out, depth + 1);
            else if (Utilities.isSupportedAudioName(f.getName())) out.add(f.getAbsolutePath());
        }
    }

    /** 查询系统媒体库中的音乐（需要读取存储权限）。 */
    public static List<FoundFile> scanMediaStore(Context ctx) {
        List<FoundFile> out = new ArrayList<FoundFile>();
        Cursor cursor = null;
        try {
            ContentResolver cr = ctx.getContentResolver();
            Uri base = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI;
            String[] projection = new String[]{
                    MediaStore.Audio.Media._ID,
                    MediaStore.Audio.Media.DISPLAY_NAME
            };
            String selection = MediaStore.Audio.Media.IS_MUSIC + "!=0";
            cursor = cr.query(base, projection, selection, null,
                    MediaStore.Audio.Media.TITLE + " ASC");
            if (cursor == null) return out;
            int idCol = cursor.getColumnIndex(MediaStore.Audio.Media._ID);
            int nameCol = cursor.getColumnIndex(MediaStore.Audio.Media.DISPLAY_NAME);
            while (cursor.moveToNext() && out.size() < 5000) {
                long id = idCol >= 0 ? cursor.getLong(idCol) : -1;
                String name = nameCol >= 0 ? cursor.getString(nameCol) : "";
                if (id < 0) continue;
                if (name != null && !name.isEmpty() && !Utilities.isSupportedAudioName(name)) continue;
                Uri uri = ContentUris.withAppendedId(base, id);
                out.add(new FoundFile(uri.toString(), name == null ? "" : name));
            }
        } catch (Throwable ignored) {
        } finally {
            if (cursor != null) try { cursor.close(); } catch (Throwable ignored) {}
        }
        return out;
    }

    /** 通过 SAF 树 URI 递归扫描文件夹（Android 5.0+）。 */
    public static List<FoundFile> scanTree(Context ctx, Uri treeUri) {
        List<FoundFile> out = new ArrayList<FoundFile>();
        if (!Api.has(21) || treeUri == null) return out;
        try {
            String treeId = Documents.treeDocumentId(treeUri);
            Uri rootDoc = Documents.buildDocumentUriUsingTree(treeUri, treeId);
            walkTree(ctx, treeUri, rootDoc, out, 0);
        } catch (Throwable ignored) {}
        return out;
    }

    private static void walkTree(Context ctx, Uri treeUri, Uri docUri, List<FoundFile> out, int depth) {
        if (depth > 12 || out.size() > 5000) return;
        Cursor cursor = null;
        try {
            String docId = Documents.documentId(docUri);
            Uri children = Documents.buildChildDocumentsUriUsingTree(treeUri, docId);
            String[] projection = new String[]{
                    Documents.column("COLUMN_DOCUMENT_ID", "_id"),
                    Documents.column("COLUMN_DISPLAY_NAME", "_display_name"),
                    Documents.column("COLUMN_MIME_TYPE", "mime_type")
            };
            cursor = ctx.getContentResolver().query(children, projection, null, null, null);
            if (cursor == null) return;
            while (cursor.moveToNext() && out.size() < 5000) {
                String childId = cursor.getString(0);
                String name = cursor.getString(1);
                String mime = cursor.getString(2);
                if (childId == null) continue;
                Uri childUri = Documents.buildDocumentUriUsingTree(treeUri, childId);
                if (Documents.column("MIME_TYPE_DIR", "vnd.android.document/directory").equals(mime)) {
                    walkTree(ctx, treeUri, childUri, out, depth + 1);
                } else if ((mime != null && mime.startsWith("audio/"))
                        || (name != null && Utilities.isSupportedAudioName(name))) {
                    out.add(new FoundFile(childUri.toString(), name == null ? "" : name));
                }
            }
        } catch (Throwable ignored) {
        } finally {
            if (cursor != null) try { cursor.close(); } catch (Throwable ignored) {}
        }
    }
}
