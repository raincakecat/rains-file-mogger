# Windows PowerShell 5.1, plus a JDK with javac.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$scanner = Join-Path $root 'Inspect-File.ps1'
$javacCommand = Get-Command javac.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
$javac = if ($javacCommand) { $javacCommand.Source } else { 'C:\Program Files\Eclipse Adoptium\jdk-17.0.21.10002-hotspot\bin\javac.exe' }
if (-not (Test-Path -LiteralPath $javac)) { throw 'javac.exe is required for File Mogger fixture tests.' }

$workspace = Join-Path ([IO.Path]::GetTempPath()) ('File Mogger Evidence ' + [guid]::NewGuid().ToString('N'))
$classes = Join-Path $workspace 'classes'
$nested = Join-Path $workspace 'mods\pack\nested'
$downloads = Join-Path $workspace 'Downloads'
try {
foreach ($directory in @($classes, $nested, $downloads)) {
    [void][IO.Directory]::CreateDirectory($directory)
}

$java = [ordered]@{
    'net/minecraft/entity/Entity.java' = 'package net.minecraft.entity; public class Entity { public double fallDistance; public void addVelocity(double x, double y, double z) {} }'
    'net/minecraft/util/hit/EntityHitResult.java' = 'package net.minecraft.util.hit; public class EntityHitResult { public net.minecraft.entity.Entity getEntity() { return null; } }'
    'net/minecraft/client/network/ClientPlayerInteractionManager.java' = 'package net.minecraft.client.network; public class ClientPlayerInteractionManager { public void attackEntity(net.minecraft.entity.Entity player, net.minecraft.entity.Entity target) {} }'
    'net/minecraftforge/event/TickEvent.java' = 'package net.minecraftforge.event; public class TickEvent { public static class ClientTickEvent {} }'
    'TracedAttack.java' = @'
import net.minecraft.entity.Entity;
import net.minecraft.util.hit.EntityHitResult;
import net.minecraft.client.network.ClientPlayerInteractionManager;
import net.minecraftforge.event.TickEvent.ClientTickEvent;
public class TracedAttack {
    Entity player;
    EntityHitResult hit;
    ClientPlayerInteractionManager controller;
    void tick(ClientTickEvent event) {
        Entity clicked = hit.getEntity();
        controller.attackEntity(player, clicked);
    }
}
'@
    'XorLoaderFixture.java' = @'
public class XorLoaderFixture extends ClassLoader {
    static final byte[] KEY = new byte[] { 90, 60, 17 };
    public void onInitializeClient() throws Exception {
        byte[] data = getClass().getResourceAsStream("/payload.bin").readAllBytes();
        for (int i = 0; i < data.length; i++) data[i] ^= KEY[i % KEY.length];
        defineClass("TracedAttack", data, 0, data.length);
    }
}
'@
    'RuntimeKeyLoaderFixture.java' = @'
import javax.crypto.Cipher;
import javax.crypto.spec.IvParameterSpec;
import javax.crypto.spec.SecretKeySpec;
public class RuntimeKeyLoaderFixture extends ClassLoader {
    static final byte[] IV = new byte[] { 16,15,14,13,12,11,10,9,8,7,6,5,4,3,2,1 };
    public void onInitializeClient() throws Exception {
        inspect(System.getenv("RAIN_CHECK_FIXTURE_KEY").getBytes("UTF-8"));
    }
    private Class<?> inspect(byte[] key) throws Exception {
        Cipher cipher = Cipher.getInstance("AES/CBC/PKCS5Padding");
        cipher.init(Cipher.DECRYPT_MODE, new SecretKeySpec(key, "AES"), new IvParameterSpec(IV));
        byte[] data = cipher.doFinal(getClass().getResourceAsStream("/payload.bin").readAllBytes());
        return defineClass("TracedAttack", data, 0, data.length);
    }
}
'@
    'NetworkOnly.java' = @'
public class NetworkOnly {
    public void fetch() throws Exception {
        new java.net.URL("https://example.invalid/mod.json").openStream().close();
    }
}
'@
    'net/minecraft/network/ClientConnection.java' = 'package net.minecraft.network; public class ClientConnection { public void send(Object packet) {} public void handleCustomPayload(Object packet) {} }'
    'net/minecraft/client/Mouse.java' = 'package net.minecraft.client; public class Mouse { public void onMouseButton(long window, int button, int action, int mods) {} public void turnPlayer() {} }'
    'net/minecraft/client/gui/hud/InGameHud.java' = 'package net.minecraft.client.gui.hud; public class InGameHud { public void renderCrosshair() {} }'
    'org/spongepowered/asm/mixin/Mixin.java' = 'package org.spongepowered.asm.mixin; import java.lang.annotation.*; @Retention(RetentionPolicy.CLASS) public @interface Mixin { Class<?>[] value(); }'
    'org/spongepowered/asm/mixin/injection/At.java' = 'package org.spongepowered.asm.mixin.injection; public @interface At { String value(); String target() default ""; }'
    'org/spongepowered/asm/mixin/injection/Inject.java' = 'package org.spongepowered.asm.mixin.injection; import java.lang.annotation.*; @Retention(RetentionPolicy.RUNTIME) public @interface Inject { String[] method(); At at(); boolean cancellable() default false; }'
    'org/spongepowered/asm/mixin/injection/callback/CallbackInfo.java' = 'package org.spongepowered.asm.mixin.injection.callback; public class CallbackInfo { public void cancel() {} }'
    'org/spongepowered/asm/mixin/injection/callback/CallbackInfoReturnable.java' = 'package org.spongepowered.asm.mixin.injection.callback; public class CallbackInfoReturnable<T> extends CallbackInfo { public void setReturnValue(T value) {} }'
    'SendHook.java' = @'
import net.minecraft.network.ClientConnection;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;
@Mixin(ClientConnection.class)
public class SendHook {
    @Inject(method="send", at=@At("HEAD"), cancellable=true)
    void quiet(Object packet, CallbackInfo callback) { callback.cancel(); }
}
'@
    'HudCancelFixture.java' = @'
import net.minecraft.client.gui.hud.InGameHud;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;
@Mixin(InGameHud.class)
public class HudCancelFixture {
    @Inject(method="renderCrosshair", at=@At("HEAD"), cancellable=true)
    void hide(CallbackInfo callback) { callback.cancel(); }
}
'@
    'net/minecraft/entity/LivingEntity.java' = 'package net.minecraft.entity; public class LivingEntity { public void takeKnockback(double strength, double x, double z) {} public void render() {} public boolean isAutoSpinAttack() { return false; } }'
    'RenderCancelFixture.java' = @'
import net.minecraft.entity.LivingEntity;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;
@Mixin(LivingEntity.class)
public class RenderCancelFixture {
    @Inject(method="render", at=@At("HEAD"), cancellable=true)
    void hide(CallbackInfo callback) { callback.cancel(); }
}
'@
    'VelocityCancelFixture.java' = @'
import net.minecraft.entity.LivingEntity;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;
@Mixin(LivingEntity.class)
public class VelocityCancelFixture {
    @Inject(method="takeKnockback", at=@At("HEAD"), cancellable=true)
    void noKnockback(double strength, double x, double z, CallbackInfo callback) { callback.cancel(); }
}
'@
    'net/minecraft/client/Keyboard.java' = 'package net.minecraft.client; public class Keyboard { public void onKey(long window, int key, int scancode, int action, int modifiers) {} }'
    'KeyboardCancelFixture.java' = @'
import net.minecraft.client.Keyboard;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;
@Mixin(Keyboard.class)
public class KeyboardCancelFixture {
    @Inject(method="onKey", at=@At("HEAD"), cancellable=true)
    void keys(long window, int key, int scancode, int action, int modifiers, CallbackInfo callback) { callback.cancel(); }
}
'@
    'ClickCancelFixture.java' = @'
import net.minecraft.client.Mouse;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;
@Mixin(Mouse.class)
public class ClickCancelFixture {
    @Inject(method="onMouseButton", at=@At("HEAD"), cancellable=true)
    void click(long window, int button, int action, int mods, CallbackInfo callback) { callback.cancel(); }
}
'@
    'MouseLookFixture.java' = @'
import net.minecraft.client.Mouse;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;
@Mixin(Mouse.class)
public class MouseLookFixture {
    @Inject(method="turnPlayer", at=@At("HEAD"), cancellable=true)
    void look(CallbackInfo callback) { callback.cancel(); }
}
'@
    'AutoSpinAttackFixture.java' = @'
import net.minecraft.entity.LivingEntity;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfoReturnable;
@Mixin(LivingEntity.class)
public class AutoSpinAttackFixture {
    @Inject(method="isAutoSpinAttack", at=@At("HEAD"), cancellable=true)
    void spin(CallbackInfoReturnable<Boolean> callback) { callback.setReturnValue(false); }
}
'@
    'PacketReceiveFixture.java' = @'
import net.minecraft.network.ClientConnection;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;
@Mixin(ClientConnection.class)
public class PacketReceiveFixture {
    @Inject(method="handleCustomPayload", at=@At("HEAD"), cancellable=true)
    void receive(Object packet, CallbackInfo callback) { callback.cancel(); }
}
'@
    'AddVelocityFixture.java' = @'
import net.minecraft.entity.Entity;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfo;
@Mixin(Entity.class)
public class AddVelocityFixture {
    @Inject(method="addVelocity", at=@At("HEAD"), cancellable=true)
    void push(double x, double y, double z, CallbackInfo callback) { callback.cancel(); }
}
'@
    'net/minecraft/item/Items.java' = 'package net.minecraft.item; public class Items { public static final Object MACE = new Object(), SHIELD = new Object(); }'
    'net/minecraft/item/AxeItem.java' = 'package net.minecraft.item; public class AxeItem {}'
    'net/minecraft/entity/player/PlayerEntity.java' = 'package net.minecraft.entity.player; public class PlayerEntity { public boolean isBlocking() { return false; } }'
    'net/minecraft/enchantment/Enchantments.java' = 'package net.minecraft.enchantment; public class Enchantments { public static final Object BREACH = new Object(); }'
    'net/minecraft/entity/player/PlayerInventory.java' = 'package net.minecraft.entity.player; public class PlayerInventory { public void setSelectedSlot(int slot) {} }'
    'net/minecraft/client/option/KeyBinding.java' = 'package net.minecraft.client.option; public class KeyBinding { public static void onKeyPressed(Object key) {} }'
    'MaceSwapFixture.java' = @'
import net.minecraft.item.Items;
import net.minecraft.entity.player.PlayerInventory;
import net.minecraft.client.option.KeyBinding;
public class MaceSwapFixture {
    PlayerInventory inventory;
    void swap() {
        Object item = Items.MACE;
        inventory.setSelectedSlot(1);
        KeyBinding.onKeyPressed(null);
    }
}
'@
    'StunSlamFixture.java' = @'
import net.minecraft.item.Items;
import net.minecraft.item.AxeItem;
import net.minecraft.entity.player.PlayerEntity;
import net.minecraft.entity.player.PlayerInventory;
import net.minecraft.client.option.KeyBinding;
import net.minecraft.enchantment.Enchantments;
public class StunSlamFixture {
    PlayerInventory inventory;
    void swap(PlayerEntity target) {
        Object mace = Items.MACE;
        Object shield = Items.SHIELD;
        Object axe = AxeItem.class;
        Object breach = Enchantments.BREACH;
        if (target.isBlocking()) inventory.setSelectedSlot(1);
        KeyBinding.onKeyPressed(null);
    }
}
'@
}

$sources = foreach ($entry in $java.GetEnumerator()) {
    $path = Join-Path $workspace $entry.Key
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $path))
    [IO.File]::WriteAllText($path, $entry.Value)
    $path
}
& $javac --release 17 -d $classes @sources
if ($LASTEXITCODE) { throw 'Could not compile the harmless fixture classes.' }

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Add-ArchiveBytes($Archive, [string]$Name, [byte[]]$Bytes) {
    $entry = $Archive.CreateEntry($Name)
    $stream = $entry.Open()
    try { $stream.Write($Bytes, 0, $Bytes.Length) } finally { $stream.Dispose() }
}
function Add-ArchiveText($Archive, [string]$Name, [string]$Text) {
    Add-ArchiveBytes $Archive $Name ([Text.Encoding]::UTF8.GetBytes($Text))
}
function Protect-Xor([byte[]]$Bytes, [byte[]]$Key) {
    $copy = [byte[]]$Bytes.Clone()
    for ($i = 0; $i -lt $copy.Length; $i++) { $copy[$i] = $copy[$i] -bxor $Key[$i % $Key.Length] }
    $copy
}
function Protect-Aes([byte[]]$Bytes, [byte[]]$Key, [byte[]]$IV) {
    $aes = [Security.Cryptography.Aes]::Create()
    try {
        $aes.Key = $Key
        $aes.IV = $IV
        $aes.Mode = [Security.Cryptography.CipherMode]::CBC
        $aes.Padding = [Security.Cryptography.PaddingMode]::PKCS7
        $encryptor = $aes.CreateEncryptor()
        try { $encryptor.TransformFinalBlock($Bytes, 0, $Bytes.Length) } finally { $encryptor.Dispose() }
    } finally { $aes.Dispose() }
}
function New-ClassArchive([string]$Path, [string]$Class, [string]$Id, [switch]$DeclareEntry) {
    $archive = [IO.Compression.ZipFile]::Open($Path, 'Create')
    try {
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, (Join-Path $classes "$Class.class"), "$Class.class")
        if ($Id) {
            $mod = @{ id = $Id }
            if ($DeclareEntry) { $mod.entrypoints = @{ client = @($Class) } }
            Add-ArchiveText $archive 'fabric.mod.json' ($mod | ConvertTo-Json -Depth 4 -Compress)
        }
    } finally { $archive.Dispose() }
}
function New-RecoveryArchive([string]$Path, [string]$Class, [hashtable]$Resources) {
    $archive = [IO.Compression.ZipFile]::Open($Path, 'Create')
    try {
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, (Join-Path $classes "$Class.class"), "$Class.class")
        Add-ArchiveText $archive 'fabric.mod.json' ((@{ id = $Class.ToLowerInvariant(); entrypoints = @{ client = @($Class) } } | ConvertTo-Json -Depth 4 -Compress))
        foreach ($resource in $Resources.GetEnumerator()) { Add-ArchiveBytes $archive $resource.Key $resource.Value }
    } finally { $archive.Dispose() }
}
function Get-MoggerReport([string]$ScanPath, [string]$Output, [switch]$Decompile, [int]$FileLimit = 200) {
    $params = @{ Path = $ScanPath; DownloadsDirectory = $Output; FileLimit = $FileLimit }
    if (-not $Decompile) { $params.NoDecompile = $true }
    & $scanner @params | Out-Null
    $logs = @(Get-ChildItem -LiteralPath $Output -File -Filter '*.log')
    if ($logs.Count -ne 1) { throw "Expected one File Mogger log in '$Output'; found $($logs.Count)." }
    Get-Content -LiteralPath $logs[0].FullName -Raw
}

$plainClass = [IO.File]::ReadAllBytes((Join-Path $classes 'TracedAttack.class'))
$xorKey = [byte[]](90, 60, 17)
$aesKey = [byte[]](1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16)
$aesIv = [byte[]](16,15,14,13,12,11,10,9,8,7,6,5,4,3,2,1)

New-ClassArchive (Join-Path $nested 'triggerbot.jar') 'TracedAttack' 'fixture-trigger' | Out-Null
$nestedOut = Join-Path $workspace 'nested-out'
[void][IO.Directory]::CreateDirectory($nestedOut)
$nestedReport = Get-MoggerReport (Join-Path $workspace 'mods') $nestedOut
if ($nestedReport -notmatch 'triggerbot\.jar' -or $nestedReport -notmatch 'entity from a hit result flows into an attack' -or $nestedReport -notmatch 'Cheat evidence') {
    throw "A nested folder scan missed the triggerbot class. $nestedReport"
}

$xorOut = Join-Path $workspace 'xor-out'
[void][IO.Directory]::CreateDirectory($xorOut)
$xorJar = Join-Path $workspace 'xor-loader.jar'
New-RecoveryArchive $xorJar 'XorLoaderFixture' @{ 'payload.bin' = (Protect-Xor $plainClass $xorKey) }
$xorReport = Get-MoggerReport $xorJar $xorOut
if ($xorReport -notmatch 'recovered encrypted classes \| payload\.bin' -or
    $xorReport -notmatch 'entity from a hit result flows into an attack.*Recovered payload\.bin > TracedAttack\.class') {
    throw "XOR recovery missed the embedded combat class. $xorReport"
}

$runtimeOut = Join-Path $workspace 'runtime-out'
[void][IO.Directory]::CreateDirectory($runtimeOut)
$runtimeJar = Join-Path $workspace 'runtime-loader.jar'
New-RecoveryArchive $runtimeJar 'RuntimeKeyLoaderFixture' @{ 'payload.bin' = (Protect-Aes $plainClass $aesKey $aesIv) }
$runtimeReport = Get-MoggerReport $runtimeJar $runtimeOut
if ($runtimeReport -notmatch 'encrypted class loader' -or
    $runtimeReport -notmatch 'Encrypted class recovery incomplete' -or
    $runtimeReport -match 'entity from a hit result flows into an attack') {
    throw "A runtime-key loader was treated as recovered or left unreported. $runtimeReport"
}

$leadRoot = Join-Path $workspace 'leads'
[void][IO.Directory]::CreateDirectory($leadRoot)
$webhookJar = Join-Path $leadRoot 'webhook.jar'
$webhookArchive = [IO.Compression.ZipFile]::Open($webhookJar, 'Create')
try { Add-ArchiveText $webhookArchive 'config.txt' 'https://discord.com/api/webhooks/123456789012345678/abcdefghijklmnopqrstuvwxyz' }
finally { $webhookArchive.Dispose() }
$networkJar = Join-Path $leadRoot 'network-only.jar'
New-ClassArchive $networkJar 'NetworkOnly' 'network-only' | Out-Null
$nestedWebhookJar = Join-Path $leadRoot 'nested-webhook.jar'
$innerWebhook = [IO.MemoryStream]::new()
$innerArchive = [IO.Compression.ZipArchive]::new($innerWebhook, 'Create', $true)
try { Add-ArchiveText $innerArchive 'payload/config.txt' 'https://discord.com/api/webhooks/123456789012345678/abcdefghijklmnopqrstuvwxyz' }
finally { $innerArchive.Dispose() }
$outerArchive = [IO.Compression.ZipFile]::Open($nestedWebhookJar, 'Create')
try {
    $entry = $outerArchive.CreateEntry('libs/bundled.jar')
    $stream = $entry.Open()
    try { $innerBytes = $innerWebhook.ToArray(); $stream.Write($innerBytes, 0, $innerBytes.Length) } finally { $stream.Dispose() }
} finally { $outerArchive.Dispose(); $innerWebhook.Dispose() }
$leadOut = Join-Path $workspace 'lead-out'
[void][IO.Directory]::CreateDirectory($leadOut)
$leadReport = Get-MoggerReport $leadRoot $leadOut
if ($leadReport -notmatch 'webhook\.jar' -or $leadReport -notmatch 'Webhook endpoint') {
    throw "A webhook lead was missed. $leadReport"
}
if ($leadReport -notmatch 'nested-webhook\.jar' -or $leadReport -notmatch 'libs/bundled\.jar > payload/config\.txt') {
    throw "A nested webhook lead was missed. $leadReport"
}
$networkBlock = [regex]::Match($leadReport, '(?ms)^network-only\.jar.*?(?=^webhook\.jar|\z)').Value
if (-not $networkBlock) { $networkBlock = [regex]::Match($leadReport, '(?ms)network-only\.jar.*').Value }
if ($networkBlock -match 'Webhook endpoint|Credential store|Persistence reference|Network API') {
    throw "A plain network API was treated as malware. $networkBlock"
}

$javaHomeBin = Join-Path (Split-Path -Parent $javac) 'java.exe'
if (-not (Test-Path -LiteralPath $javaHomeBin) -and -not (Get-Command java.exe -CommandType Application -ErrorAction SilentlyContinue)) {
    throw 'java.exe is required to verify decompiled source.'
}
$sourceOut = Join-Path $workspace 'source-out'
[void][IO.Directory]::CreateDirectory($sourceOut)
$sourceReport = Get-MoggerReport (Join-Path $nested 'triggerbot.jar') $sourceOut -Decompile
if ($sourceReport -notmatch 'Decompiled source' -or $sourceReport -notmatch 'attackEntity' -or $sourceReport -notmatch 'TracedAttack') {
    throw "Decompiled source for the flagged class was missing. $sourceReport"
}

$capRoot = Join-Path $workspace 'cap'
[void][IO.Directory]::CreateDirectory($capRoot)
Copy-Item -LiteralPath (Join-Path $nested 'triggerbot.jar') -Destination (Join-Path $capRoot 'one.jar')
Copy-Item -LiteralPath (Join-Path $nested 'triggerbot.jar') -Destination (Join-Path $capRoot 'two.jar')
Copy-Item -LiteralPath (Join-Path $nested 'triggerbot.jar') -Destination (Join-Path $capRoot 'three.jar')
$capOut = Join-Path $workspace 'cap-out'
[void][IO.Directory]::CreateDirectory($capOut)
$capReport = Get-MoggerReport $capRoot $capOut -FileLimit 2
if ($capReport -notmatch 'Folder scan stopped at the 2 file limit' -or $capReport -notmatch 'additional supported files were not checked') {
    throw "The folder file cap was not reported clearly. $capReport"
}

$configRoot = Join-Path $workspace 'config-case'
[void][IO.Directory]::CreateDirectory($configRoot)
Copy-Item -LiteralPath (Join-Path $nested 'triggerbot.jar') -Destination (Join-Path $configRoot 'triggerbot.jar')
[IO.File]::WriteAllText((Join-Path $configRoot 'modules.json'), '{"enabled":["KillAura","AutoTotem"]}')
$configOut = Join-Path $workspace 'config-out'
[void][IO.Directory]::CreateDirectory($configOut)
$configReport = Get-MoggerReport (Join-Path $configRoot 'triggerbot.jar') $configOut
if ($configReport -notmatch 'modules\.json' -or $configReport -notmatch 'Nearby config or script label \| KillAura') {
    throw "A nearby config label was missed. $configReport"
}

$packedRoot = Join-Path $workspace 'packed-case'
[void][IO.Directory]::CreateDirectory($packedRoot)
$sevenZip = @(
    (Join-Path ${env:ProgramFiles} '7-Zip\7z.exe'),
    (Join-Path ${env:ProgramFiles(x86)} '7-Zip\7z.exe')
) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
$packedArchive = Join-Path $packedRoot 'quarterly-pack.7z'
if ($sevenZip) {
    & $sevenZip a -y $packedArchive (Join-Path $nested 'triggerbot.jar') | Out-Null
    if ($LASTEXITCODE) { throw 'Could not create the 7z fixture.' }
} else {
    [IO.File]::WriteAllBytes($packedArchive, [byte[]](0x37,0x7A,0xBC,0xAF,0x27,0x1C,0,0))
}
$packedOut = Join-Path $workspace 'packed-out'
[void][IO.Directory]::CreateDirectory($packedOut)
$packedReport = Get-MoggerReport $packedRoot $packedOut
if ($sevenZip) {
    if ($packedReport -notmatch 'triggerbot\.jar' -or $packedReport -notmatch 'entity from a hit result flows into an attack') {
        throw "A 7z archive hid the inner triggerbot JAR. $packedReport"
    }
} elseif ($packedReport -notmatch 'RAR or 7z inspection needs 7-Zip') {
    throw "A 7z archive without 7-Zip was treated as fully inspected. $packedReport"
}

$mixinRoot = Join-Path $workspace 'mixin-case'
[void][IO.Directory]::CreateDirectory($mixinRoot)
New-ClassArchive (Join-Path $mixinRoot 'send-hook.jar') 'SendHook' 'fixture-send-hook' | Out-Null
New-ClassArchive (Join-Path $mixinRoot 'hud-cancel.jar') 'HudCancelFixture' 'fixture-hud-cancel' | Out-Null
New-ClassArchive (Join-Path $mixinRoot 'render-cancel.jar') 'RenderCancelFixture' 'fixture-render-cancel' | Out-Null
New-ClassArchive (Join-Path $mixinRoot 'velocity-cancel.jar') 'VelocityCancelFixture' 'fixture-velocity-cancel' | Out-Null
New-ClassArchive (Join-Path $mixinRoot 'click-cancel.jar') 'ClickCancelFixture' 'fixture-click-cancel' | Out-Null
New-ClassArchive (Join-Path $mixinRoot 'mouse-look.jar') 'MouseLookFixture' 'fixture-mouse-look' | Out-Null
New-ClassArchive (Join-Path $mixinRoot 'auto-spin.jar') 'AutoSpinAttackFixture' 'fixture-auto-spin' | Out-Null
New-ClassArchive (Join-Path $mixinRoot 'packet-receive.jar') 'PacketReceiveFixture' 'fixture-packet-receive' | Out-Null
New-ClassArchive (Join-Path $mixinRoot 'add-velocity.jar') 'AddVelocityFixture' 'fixture-add-velocity' | Out-Null
$mixinOut = Join-Path $workspace 'mixin-out'
[void][IO.Directory]::CreateDirectory($mixinOut)
$mixinReport = Get-MoggerReport $mixinRoot $mixinOut
if ($mixinReport -notmatch 'send-hook\.jar' -or $mixinReport -notmatch 'Packet send cancel \| SendHook') {
    throw "A packet Mixin cancel was missed. $mixinReport"
}
if ($mixinReport -notmatch 'click-cancel\.jar' -or $mixinReport -notmatch 'Click cancel hook \| ClickCancelFixture') {
    throw "A mouse click Mixin cancel was missed. $mixinReport"
}
if ($mixinReport -match 'Keyboard input cancel \| HudCancelFixture|Attack cancel hook \| HudCancelFixture|Packet send cancel \| HudCancelFixture|HudCancelFixture\.hide') {
    throw "A HUD render cancel was treated as a gameplay Mixin hook. $mixinReport"
}
if ($mixinReport -match 'Combat or movement mixin cancel \| RenderCancelFixture|Velocity mixin hook \| RenderCancelFixture|RenderCancelFixture\.hide') {
    throw "An entity render cancel was treated as a gameplay Mixin hook. $mixinReport"
}
if ($mixinReport -match 'Click cancel hook \| MouseLookFixture|Combat or movement mixin cancel \| AutoSpinAttackFixture|Packet send cancel \| PacketReceiveFixture|Velocity mixin hook \| AddVelocityFixture') {
    throw "An ordinary look, spin, receive, or interpolation Mixin was treated as a cheat hook. $mixinReport"
}
if ($mixinReport -notmatch 'Velocity mixin hook \| VelocityCancelFixture' -or $mixinReport -notmatch 'Cheat name: .*Velocity') {
    throw "A knockback Mixin cancel was not named Velocity. $mixinReport"
}

$macroRoot = Join-Path $workspace 'macro-case'
[void][IO.Directory]::CreateDirectory($macroRoot)
New-ClassArchive (Join-Path $macroRoot 'keyboard-cancel.jar') 'KeyboardCancelFixture' 'fixture-keyboard-cancel' | Out-Null
New-ClassArchive (Join-Path $macroRoot 'mace-swap.jar') 'MaceSwapFixture' 'fixture-mace-swap' | Out-Null
New-ClassArchive (Join-Path $macroRoot 'stun-slam.jar') 'StunSlamFixture' 'fixture-stun-slam' | Out-Null
$macroOut = Join-Path $workspace 'macro-out'
[void][IO.Directory]::CreateDirectory($macroOut)
$macroReport = Get-MoggerReport $macroRoot $macroOut
if ($macroReport -notmatch 'keyboard-cancel\.jar' -or $macroReport -notmatch 'Keyboard input cancel \| KeyboardCancelFixture') {
    throw "A keyboard Mixin cancel was missed. $macroReport"
}
if ($macroReport -notmatch 'mace-swap\.jar' -or $macroReport -notmatch 'AutoMace combat automation') {
    throw "A mace swap with a forced key press was missed. $macroReport"
}
if ($macroReport -notmatch 'stun-slam\.jar' -or $macroReport -notmatch 'StunSlam combat automation' -or $macroReport -notmatch 'BreachSwap combat automation') {
    throw "A shield, axe, and Breach mace swap was not named StunSlam and BreachSwap. $macroReport"
}
if ($macroReport -notmatch 'Malware: No' -or $macroReport -notmatch 'Cheat: Yes' -or $macroReport -notmatch 'Cheat name: .*AutoMace' -or $macroReport -notmatch 'Cheat name: .*StunSlam') {
    throw "File Mogger did not state malware, cheat, cheat name, and why. $macroReport"
}
if ($macroReport -match 'Modrinth: Skipped by scan options') {
    throw "File Mogger skipped the Modrinth lookup by default. $macroReport"
}

'PASS: nested folder scan, XOR recovery, runtime-key incomplete recovery, webhook lead, nested webhook lead, network API ignored, decompiled source, folder cap, nearby config labels, 7z contents, HUD Mixin cancels ignored, keyboard Mixin cancel, mace swap key press, StunSlam and BreachSwap names, File Mogger verdict, and default Modrinth lookup'
} finally {
    $resolved = Get-Item -LiteralPath $workspace -ErrorAction SilentlyContinue
    $temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
    if ($resolved -and $resolved.FullName -eq $workspace -and $resolved.Parent.FullName -eq $temp -and
        $resolved.Name -match '^File Mogger Evidence [0-9a-f]{32}$' -and
        -not ($resolved.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Remove-Item -LiteralPath $resolved.FullName -Recurse -Force
    }
    if (Test-Path -LiteralPath $workspace) { throw 'File Mogger test workspace was not cleaned up.' }
}
