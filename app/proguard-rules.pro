# GuruStream uses no reflection-based or JavascriptInterface bridges, so default rules are enough.
-keepattributes *Annotation*, Signature

-assumenosideeffects class android.util.Log {
    public static int v(...);
    public static int d(...);
    public static int i(...);
}
