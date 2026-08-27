# Flutter enables R8 for release. ML Kit subject segmentation is loaded
# through Play Services / JNI; R8 cannot see those upcalls and will strip
# the Java wrappers, which looks like "auto-cutout works in debug only".
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_** { *; }
-keep class com.google_mlkit_subject_segmentation.** { *; }
-keep class com.google_mlkit_commons.** { *; }
-dontwarn com.google.mlkit.**
-dontwarn com.google.android.gms.**
