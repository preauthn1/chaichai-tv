# SnakeYAML's bean introspector references java.beans, which Android lacks. We only
# use SafeConstructor with plain maps/lists, so that code path is never reached.
-dontwarn java.beans.**
-keep class org.yaml.snakeyaml.** { *; }
