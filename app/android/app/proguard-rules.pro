# The core calls it by name over JNI (vaelik-app `security::android`): R8
# sees no use of it and takes it out, and the vault's device key with it.
-keep class com.hesperialabs.vaelik.VaultKeystore {
    public static byte[] create(java.lang.String, boolean);
    public static byte[] read(java.lang.String, boolean);
    public static byte[] remove(java.lang.String, boolean);
}
