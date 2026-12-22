package com.makasounder.mobile.compat;

import android.content.Context;
import android.net.Uri;

import java.lang.reflect.Method;

/**
 * SAF DocumentsContract 兼容层（API 19+）。全部反射实现，本类自身只用 API 1 类型。
 * 低版本返回空，调用方（文件选择器）已用 Api.has(19/21) 分支保护。
 */
public final class Documents {
    private Documents() {}

    public static boolean available() { return Api.has(19); }

    /** DocumentsContract.getTreeDocumentId(Uri)，API 21+。 */
    public static String treeDocumentId(Uri treeUri) {
        if (!Api.has(21)) return null;
        Object r = callStatic("android.provider.DocumentsContract", "getTreeDocumentId",
                new Class<?>[]{Uri.class}, treeUri);
        return r instanceof String ? (String) r : null;
    }

    /** DocumentsContract.buildDocumentUriUsingTree(Uri,String)，API 21+。 */
    public static Uri buildDocumentUriUsingTree(Uri treeUri, String docId) {
        if (!Api.has(21)) return null;
        Object r = callStatic("android.provider.DocumentsContract", "buildDocumentUriUsingTree",
                new Class<?>[]{Uri.class, String.class}, treeUri, docId);
        return r instanceof Uri ? (Uri) r : null;
    }

    /** DocumentsContract.getDocumentId(Uri)，API 19+。 */
    public static String documentId(Uri docUri) {
        if (!Api.has(19)) return null;
        Object r = callStatic("android.provider.DocumentsContract", "getDocumentId",
                new Class<?>[]{Uri.class}, docUri);
        return r instanceof String ? (String) r : null;
    }

    /** DocumentsContract.buildChildDocumentsUriUsingTree(Uri,String)，API 21+。 */
    public static Uri buildChildDocumentsUriUsingTree(Uri treeUri, String docId) {
        if (!Api.has(21)) return null;
        Object r = callStatic("android.provider.DocumentsContract", "buildChildDocumentsUriUsingTree",
                new Class<?>[]{Uri.class, String.class}, treeUri, docId);
        return r instanceof Uri ? (Uri) r : null;
    }

    /** 取 DocumentsContract.Document 的列名常量（API 21+）。 */
    public static String column(String name, String fallback) {
        return Api.intFieldStr("android.provider.DocumentsContract$Document", name, fallback);
    }

    private static Object callStatic(String cls, String method, Class<?>[] sig, Object... args) {
        return Api.callStatic(cls, method, sig, args);
    }
}
