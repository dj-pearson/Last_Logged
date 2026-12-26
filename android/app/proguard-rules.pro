# Supabase
-keep class io.github.jan.supabase.** { *; }
-keep class io.ktor.** { *; }

# Kotlinx Serialization
-keepattributes *Annotation*, InnerClasses
-dontnote kotlinx.serialization.AnnotationsKt
-keepclassmembers class kotlinx.serialization.json.** { *** Companion; }
-keepclasseswithmembers class kotlinx.serialization.json.** { kotlinx.serialization.KSerializer serializer(...); }
-keep,includedescriptorclasses class com.pearsonmedia.lastlogged.**$$serializer { *; }
-keepclassmembers class com.pearsonmedia.lastlogged.** { *** Companion; }
-keepclasseswithmembers class com.pearsonmedia.lastlogged.** { kotlinx.serialization.KSerializer serializer(...); }

# Room
-keep class * extends androidx.room.RoomDatabase
-keep @androidx.room.Entity class *
-dontwarn androidx.room.paging.**

# Ktor's debugger check uses JVM management classes that Android doesn't have. It
# catches the failure itself.
-dontwarn java.lang.management.**

# Crash reports and the app_error event name the kind of error. A shortened name says nothing.
-keepnames class * extends java.lang.Throwable
