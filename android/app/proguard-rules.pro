# ---------------------------------------------------------------------------
# flutter_local_notifications 的调度提醒在 release 包里必须保住 Gson 的泛型签名
#
# 插件用 `new TypeToken<ArrayList<NotificationDetails>>() {}` 这种匿名子类
# 反序列化已调度的通知。AGP 8 的 R8 full mode 会把匿名类的 Signature 属性
# 裁掉，Gson 解析时抛 `RuntimeException: Missing type parameter.`：
#   - zonedSchedule 保存调度数据时抛异常 → 提醒登记失败
#   - 到点后 ScheduledNotificationReceiver 解析 intent 里的 JSON 再抛一次
#     → 闹钟虽然响了，通知却发不出来
# debug 包不做 R8，所以只有 release 包会中招（见
# https://github.com/MaikuB/flutter_local_notifications/issues/2392）。
# ---------------------------------------------------------------------------

# Gson 需要类文件里的泛型签名和注解来反射出真实类型
-keepattributes Signature
-keepattributes *Annotation*
-keepattributes InnerClasses,EnclosingMethod

# Gson 自身的 TypeToken 及其匿名子类（`new TypeToken<...>() {}`）
-keep class com.google.gson.reflect.TypeToken { *; }
-keep class * extends com.google.gson.reflect.TypeToken

# Gson 的 TypeAdapter / 工厂等扩展点，防止被裁掉
-keep class * extends com.google.gson.TypeAdapter
-keep class * implements com.google.gson.TypeAdapterFactory
-keep class * implements com.google.gson.JsonSerializer
-keep class * implements com.google.gson.JsonDeserializer

# 通知插件自己的模型类（靠反射读写 JSON 字段，不能混淆）
-keep class com.dexterous.flutterlocalnotifications.** { *; }
