param(
    [string]$ModuleRoot = (Split-Path -Parent $PSScriptRoot),
    [string]$HarmonyDirectory
)

$ErrorActionPreference = 'Stop'
$gameRoot = (Resolve-Path -LiteralPath (Join-Path $ModuleRoot '../..')).Path
if (!$HarmonyDirectory) {
    $localHarmony = Join-Path $gameRoot 'Modules/Bannerlord.Harmony/bin/Win64_Shipping_Client'
    $workshopHarmony = Join-Path $gameRoot '../../workshop/content/261550/2859188632/bin/Win64_Shipping_Client'
    $HarmonyDirectory = if (Test-Path -LiteralPath $localHarmony) { $localHarmony } else { $workshopHarmony }
}
$assemblyDirectories = @(
    (Join-Path $gameRoot 'bin/Win64_Shipping_Client'),
    (Join-Path $gameRoot 'Modules/Native/bin/Win64_Shipping_Client'),
    (Join-Path $gameRoot 'Modules/SandBox/bin/Win64_Shipping_Client'),
    $HarmonyDirectory,
    (Join-Path $ModuleRoot 'bin/Release')
)
$resolver = [System.ResolveEventHandler]{
    param($sender, $eventArgs)
    $assemblyFile = ([System.Reflection.AssemblyName]$eventArgs.Name).Name + '.dll'
    foreach ($directory in $assemblyDirectories) {
        $candidate = Join-Path $directory $assemblyFile
        if (Test-Path -LiteralPath $candidate) {
            return [System.Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath $candidate).Path)
        }
    }
    return $null
}
[AppDomain]::CurrentDomain.add_AssemblyResolve($resolver)

try {
    $references = @(
        'System.Core.dll',
        'System.Xml.dll',
        'System.Runtime.Serialization.dll',
        ([System.Reflection.Assembly]::Load('netstandard, Version=2.0.0.0, Culture=neutral, PublicKeyToken=cc7b13ffcd2ddd51').Location)
    )
    foreach ($name in @('TaleWorlds.Library', 'TaleWorlds.ObjectSystem', 'TaleWorlds.SaveSystem', 'TaleWorlds.Core',
            'TaleWorlds.CampaignSystem', 'TaleWorlds.CampaignSystem.ViewModelCollection',
            'TaleWorlds.Core.ViewModelCollection', 'TaleWorlds.Localization',
            'TaleWorlds.Engine.GauntletUI', 'TaleWorlds.GauntletUI', 'TaleWorlds.ScreenSystem',
            'TaleWorlds.DotNet', 'TaleWorlds.Engine', 'TaleWorlds.MountAndBlade',
            'TaleWorlds.MountAndBlade.View', 'SandBox.View', 'SandBox.GauntletUI', '0Harmony', 'Brainrot')) {
        foreach ($directory in $assemblyDirectories) {
            $candidate = Join-Path $directory ($name + '.dll')
            if (Test-Path -LiteralPath $candidate) {
                $loaded = [System.Reflection.Assembly]::LoadFrom((Resolve-Path -LiteralPath $candidate).Path)
                $references += $loaded.Location
                break
            }
        }
    }

    # Uses the installed managed assemblies; no game or native renderer is started.
    Add-Type -ReferencedAssemblies $references -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Collections;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Runtime.Serialization;
using System.Xml;
using HarmonyLib;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.CampaignSystem.Party.PartyComponents;
using TaleWorlds.CampaignSystem.SceneInformationPopupTypes;
using TaleWorlds.CampaignSystem.ViewModelCollection;
using TaleWorlds.CampaignSystem.ViewModelCollection.Encyclopedia.Items;
using TaleWorlds.CampaignSystem.ViewModelCollection.Encyclopedia.Pages;
using TaleWorlds.CampaignSystem.ViewModelCollection.GameMenu.Recruitment;
using TaleWorlds.Core;
using TaleWorlds.Core.ImageIdentifiers;
using TaleWorlds.Core.ViewModelCollection;
using TaleWorlds.Core.ViewModelCollection.Selector;
using TaleWorlds.Engine;
using TaleWorlds.Localization;
using TaleWorlds.MountAndBlade;
using TaleWorlds.MountAndBlade.View.Tableaus;
using TaleWorlds.MountAndBlade.View.Tableaus.Thumbnails;
using TaleWorlds.ObjectSystem;
using Path = System.IO.Path;

public static class BrainrotPreviewChecks
{
    private static readonly Type Preview = Assembly.Load("Brainrot").GetType("Brainrot.BrainrotPartyPreview", true);
    private static readonly Type EncyclopediaPreview = Preview.Assembly.GetType("Brainrot.BrainrotEncyclopediaPreview", true);
    private static readonly Type MapVisuals = Preview.Assembly.GetType("Brainrot.BrainrotCampaignMapVisuals", true);
    private static readonly Type WeddingPreview = Preview.Assembly.GetType("Brainrot.BrainrotWeddingPreview", true);
    private static readonly Type HiddenMount = Preview.Assembly.GetType("Brainrot.BrainrotHiddenMount", true);
    private static readonly Type Portraits = Assembly.Load("Brainrot").GetType("Brainrot.BrainrotTroopPortraits", true);
    private static readonly Type Selector = Assembly.Load("Brainrot").GetType("Brainrot.BrainrotSkinSelector", true);
    private static readonly Type Renderer = Assembly.Load("Brainrot").GetType("Brainrot.BrainrotAgentBodyRenderer", true);
    private const BindingFlags Hidden = BindingFlags.NonPublic | BindingFlags.Static;
    private static int SimulatedActionCount;
    private static int EarlyActionLookups;
    private static CharacterCode NativeRecruitmentPortrait;

    private sealed class PreviewTroop : BasicCharacterObject
    {
        private readonly Equipment equipment;

        internal PreviewTroop(string id, Equipment equipment)
        {
            StringId = id;
            this.equipment = equipment;
        }

        public override Equipment Equipment { get { return equipment; } }

        public override BodyProperties GetBodyProperties(Equipment source, int seed = -1)
        {
            return BodyProperties.Default;
        }
    }

    private static bool SuppressTestLog()
    {
        return false;
    }

    private static bool ActionCountPrefix(ref int __result)
    {
        __result = SimulatedActionCount;
        return false;
    }

    private static bool ActionLookupPrefix(ref int __result)
    {
        if (SimulatedActionCount == 0) EarlyActionLookups++;
        __result = SimulatedActionCount == 0 ? -1 : 7;
        return false;
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new Exception(message);
        Console.WriteLine("PASS: " + message);
    }

    private static bool AcceptSkinFixture(ref bool __result) { __result = true; return false; }
    private static bool FailSkinSave;
    private static string SkinFixtureDirectory;
    private static TaleWorlds.Library.MBReadOnlyList<Hero> AliveHeroFixtures;

    private static bool GetAliveHeroFixtures(ref TaleWorlds.Library.MBReadOnlyList<Hero> __result)
    {
        __result = AliveHeroFixtures;
        return false;
    }

    private static bool RedirectSkinSave(ref string directory)
    {
        if (FailSkinSave) throw new IOException("Simulated preferences write failure");
        directory = SkinFixtureDirectory;
        return true;
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    private static string ReadTroopName(BasicCharacterObject character)
    {
        return character.Name.ToString();
    }

    private static void RunTroopNameChecks(XmlElement[] entries)
    {
        Type names = Preview.Assembly.GetType("Brainrot.BrainrotTroopNames", true);
        var install = names.GetMethod("Install", Hidden);
        var uninstall = names.GetMethod("Uninstall", Hidden);
        var nativeNameField = AccessTools.Field(typeof(BasicCharacterObject), "_basicName");
        var nativeName = new TextObject("Native troop name");
        var troop = (CharacterObject)FormatterServices.GetUninitializedObject(typeof(CharacterObject));
        nativeNameField.SetValue(troop, nativeName);
        try
        {
            install.Invoke(null, null);
            install.Invoke(null, null);
            var baseGetter = AccessTools.DeclaredPropertyGetter(typeof(BasicCharacterObject), "Name");
            var campaignGetter = AccessTools.DeclaredPropertyGetter(typeof(CharacterObject), "Name");
            Check(Harmony.GetPatchInfo(baseGetter).Owners.Contains("Brainrot.TroopNames") &&
                Harmony.GetPatchInfo(campaignGetter).Owners.Contains("Brainrot.TroopNames"),
                "Troop names install on both real character getters before native actions are ready");
            foreach (var entry in entries)
            {
                troop.StringId = entry.GetAttribute("troop_id");
                string expected = entry.GetAttribute("display_name").Trim();
                if (ReadTroopName(troop) != expected || baseGetter.Invoke(troop, null).ToString() != expected ||
                    !ReferenceEquals(nativeNameField.GetValue(troop), nativeName))
                    throw new Exception("Display name or original name changed for " + troop.StringId);
            }
            Check(true, "All " + entries.Length + " catalog display names reach character labels without overwriting native names");

            troop.StringId = "STURGIAN_VETERAN_BOWMAN";
            Check(ReadTroopName(troop) == "TF2 Heavy", "Troop name lookups preserve case-insensitive catalog IDs");

            Type unitVm = Assembly.Load("TaleWorlds.CampaignSystem.ViewModelCollection").GetType(
                "TaleWorlds.CampaignSystem.ViewModelCollection.Encyclopedia.Items.EncyclopediaUnitVM", true);
            object unit = FormatterServices.GetUninitializedObject(unitVm);
            AccessTools.Field(unitVm, "_character").SetValue(unit, troop);
            unitVm.GetMethod("RefreshValues").Invoke(unit, null);
            Check((string)unitVm.GetProperty("NameText").GetValue(unit, null) == "TF2 Heavy",
                "The installed troop-tree view model displays the configured meme name");

            troop.StringId = "unmapped_name_check";
            AccessTools.Field(typeof(CharacterObject), "_occupation").SetValue(troop, Occupation.Soldier);
            var resolveTroop = AccessTools.DeclaredMethod(Preview, "TryGetTroopReplacement");
            object[] fallback = { troop, null, false, null };
            Check((bool)resolveTroop.Invoke(null, fallback) && (string)fallback[1] == "shrek_body_armor" &&
                ReferenceEquals(campaignGetter.Invoke(troop, null), nativeName),
                "An unmapped soldier receives Shrek and keeps the original troop name");
            AccessTools.Field(typeof(CharacterObject), "_occupation").SetValue(troop, Occupation.Townsfolk);
            Check(!(bool)resolveTroop.Invoke(null, new object[] { troop, null, false, null }),
                "Generic civilian displays do not receive the troop fallback");
            var original = new CharacterObject { StringId = "looter" };
            AccessTools.Field(typeof(CharacterObject), "_originCharacter").SetValue(troop, original);
            object[] generated = { troop, null, true, null };
            Check((bool)resolveTroop.Invoke(null, generated) && (string)generated[1] == "vector_body_armor",
                "A generated troop keeps the original troop's explicit mapping ahead of the fallback");
            AccessTools.Field(typeof(CharacterObject), "_originCharacter").SetValue(troop, null);
            troop.StringId = "";
            Check(ReferenceEquals(campaignGetter.Invoke(troop, null), nativeName),
                "Characters without an ID retain their native names");

            var basic = (BasicCharacterObject)FormatterServices.GetUninitializedObject(typeof(BasicCharacterObject));
            basic.StringId = "sturgian_veteran_bowman";
            nativeNameField.SetValue(basic, nativeName);
            Check(ReadTroopName(basic) == "TF2 Heavy", "Basic mission characters use the same configured troop names");
            AccessTools.Field(typeof(BasicCharacterObject), "_isBasicHero").SetValue(basic, true);
            Check(ReferenceEquals(baseGetter.Invoke(basic, null), nativeName), "Basic hero names bypass troop replacements");

            var hero = (Hero)FormatterServices.GetUninitializedObject(typeof(Hero));
            var heroName = new TextObject("Original companion name");
            AccessTools.Field(typeof(Hero), "_name").SetValue(hero, heroName);
            AccessTools.Field(typeof(CharacterObject), "_heroObject").SetValue(troop, hero);
            troop.StringId = "sturgian_veteran_bowman";
            Check(ReferenceEquals(campaignGetter.Invoke(troop, null), heroName),
                "Player and companion names remain native even if their ID matches a mapped troop");
            AccessTools.Field(typeof(CharacterObject), "_heroObject").SetValue(troop, null);
        }
        finally
        {
            uninstall.Invoke(null, null);
        }
        Check(!Harmony.GetAllPatchedMethods().Any(method => Harmony.GetPatchInfo(method).Owners.Contains("Brainrot.TroopNames")) &&
            ReferenceEquals(AccessTools.DeclaredPropertyGetter(typeof(CharacterObject), "Name").Invoke(troop, null), nativeName),
            "Removing troop name hooks restores the original name on the same campaign character");
    }

    private static void RunSkinChecks()
    {
        Assembly module = Preview.Assembly;
        Type store = module.GetType("Brainrot.HeroSkinPreferences");
        Type skins = module.GetType("Brainrot.BrainrotHeroSkins");
        var heroesField = store.GetField("Heroes");
        var campaignField = store.GetField("CampaignId");
        var save = store.GetMethod("Save", BindingFlags.NonPublic | BindingFlags.Instance);
        var load = store.GetMethod("Load", Hidden);
        var pathMethod = store.GetMethod("FilePath", Hidden);
        string directory = Path.Combine(Path.GetTempPath(), "BrainrotSkinChecks-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(directory);
        try
        {
            object data = Activator.CreateInstance(store, true);
            campaignField.SetValue(data, "campaign/a");
            var choices = (Dictionary<string, string>)heroesField.GetValue(data);
            choices["player"] = "shrek";
            choices["companion"] = "mike";
            string path = (string)pathMethod.Invoke(null, new object[] { directory, "campaign/a" });
            string otherPath = (string)pathMethod.Invoke(null, new object[] { directory, "campaign/b" });
            Check(path != otherPath && Path.GetDirectoryName(path) == directory,
                "Campaign preference paths are isolated and cannot escape the preferences directory");
            save.Invoke(data, new object[] { directory });
            object restored = load.Invoke(null, new object[] { directory, "campaign/a" });
            var restoredChoices = (Dictionary<string, string>)heroesField.GetValue(restored);
            Check(restoredChoices["player"] == "shrek" && restoredChoices["companion"] == "mike",
                "Different hero skin selections survive a JSON save and reload");
            Check(!File.ReadAllText(path).Contains("TaleWorlds") && File.ReadAllText(path).Contains("shrek"),
                "Preferences contain only campaign, hero and skin identifiers, without saved game objects");
            choices.Remove("player");
            save.Invoke(data, new object[] { directory });
            restored = load.Invoke(null, new object[] { directory, "campaign/a" });
            Check(!((Dictionary<string, string>)heroesField.GetValue(restored)).ContainsKey("player") && File.Exists(path + ".bak"),
                "Default restoration persists and atomic replacement preserves a previous preference file");
            string validJson = File.ReadAllText(path);
            File.WriteAllText(path, "invalid-json");
            bool rejected = false;
            try { load.Invoke(null, new object[] { directory, "campaign/a" }); }
            catch (TargetInvocationException) { rejected = true; }
            Check(rejected, "Corrupt preference files are rejected for the runtime default fallback");
            File.WriteAllText(path, validJson);

            var prefsField = AccessTools.Field(skins, "preferences");
            var pendingField = AccessTools.Field(skins, "pending");
            object previousPrefs = prefsField.GetValue(null), previousPending = pendingField.GetValue(null);
            var gameField = AccessTools.Field(typeof(Game), "_current");
            var setCampaign = AccessTools.PropertySetter(typeof(Campaign), "Current");
            Game previousGame = Game.Current;
            Campaign previousCampaign = Campaign.Current;
            var mocks = new Harmony("Brainrot.PreviewChecks.SkinState");
            SkinFixtureDirectory = directory;
            mocks.Patch(AccessTools.Method(skins, "EnsureCampaign"), prefix: new HarmonyMethod(typeof(BrainrotPreviewChecks), "AcceptSkinFixture"));
            mocks.Patch(save, prefix: new HarmonyMethod(typeof(BrainrotPreviewChecks), "RedirectSkinSave"));
            try
            {
                choices["player"] = "shrek";
                prefsField.SetValue(null, data);
                pendingField.SetValue(null, null);
                var player = (Hero)FormatterServices.GetUninitializedObject(typeof(Hero)); player.StringId = "player";
                var companion = (Hero)FormatterServices.GetUninitializedObject(typeof(Hero)); companion.StringId = "companion";
                var brother = (Hero)FormatterServices.GetUninitializedObject(typeof(Hero)); brother.StringId = "nathanos";
                var outsider = (Hero)FormatterServices.GetUninitializedObject(typeof(Hero)); outsider.StringId = "outsider";
                var playerClan = (Clan)FormatterServices.GetUninitializedObject(typeof(Clan));
                AccessTools.Field(typeof(Hero), "_companionOf").SetValue(companion, playerClan);
                AccessTools.Field(typeof(Hero), "_clan").SetValue(brother, playerClan);
                AccessTools.Field(typeof(Hero), "_clan").SetValue(outsider, FormatterServices.GetUninitializedObject(typeof(Clan)));
                var playerCharacter = (CharacterObject)FormatterServices.GetUninitializedObject(typeof(CharacterObject));
                AccessTools.PropertySetter(typeof(CharacterObject), "HeroObject").Invoke(playerCharacter, new object[] { player });
                var game = (Game)FormatterServices.GetUninitializedObject(typeof(Game));
                game.PlayerTroop = playerCharacter;
                gameField.SetValue(null, game);
                var campaign = (Campaign)FormatterServices.GetUninitializedObject(typeof(Campaign));
                AccessTools.PropertySetter(typeof(Campaign), "PlayerDefaultFaction").Invoke(campaign, new object[] { playerClan });
                setCampaign.Invoke(null, new object[] { campaign });
                skins.GetMethod("Begin", Hidden).Invoke(null, null);
                skins.GetMethod("Choose", Hidden).Invoke(null, new object[] { player, "luigi" });
                var select = skins.GetMethod("Selection", Hidden);
                Check((string)select.Invoke(null, new object[] { player }) == "luigi" &&
                    (string)select.Invoke(null, new object[] { companion }) == "mike" && choices["player"] == "shrek",
                    "Inventory preview choices are isolated per hero and leave committed choices unchanged");
                skins.GetMethod("Reset", Hidden).Invoke(null, null);
                Check((string)select.Invoke(null, new object[] { player }) == "shrek", "Inventory Reset restores the original skin selection");
                skins.GetMethod("Choose", Hidden).Invoke(null, new object[] { player, "luigi" });
                skins.GetMethod("End", Hidden).Invoke(null, null);
                Check((string)select.Invoke(null, new object[] { player }) == "shrek", "Closing without a successful Done discards pending skin changes");
                skins.GetMethod("Begin", Hidden).Invoke(null, null);
                skins.GetMethod("Choose", Hidden).Invoke(null, new object[] { player, "luigi" });
                skins.GetMethod("Commit", Hidden).Invoke(null, null);
                skins.GetMethod("End", Hidden).Invoke(null, null);
                Check((string)select.Invoke(null, new object[] { player }) == "luigi", "Successful inventory completion commits the selected skin");
                skins.GetMethod("Begin", Hidden).Invoke(null, null);
                skins.GetMethod("Choose", Hidden).Invoke(null, new object[] { player, "shrek" });
                FailSkinSave = true;
                try { skins.GetMethod("Commit", Hidden).Invoke(null, null); }
                catch (TargetInvocationException) { }
                skins.GetMethod("End", Hidden).Invoke(null, null);
                Check((string)select.Invoke(null, new object[] { player }) == "luigi", "A failed preference write retains the last committed skin");
                FailSkinSave = false;
                skins.GetMethod("Begin", Hidden).Invoke(null, null);
                Type skinType = skins.GetNestedType("Skin", BindingFlags.NonPublic);
                var options = (IList)Activator.CreateInstance(typeof(List<>).MakeGenericType(skinType));
                foreach (string key in new[] { "shrek", "mike", "luigi" })
                {
                    object skin = Activator.CreateInstance(skinType, true);
                    AccessTools.Field(skinType, "Id").SetValue(skin, key);
                    AccessTools.Field(skinType, "Name").SetValue(skin, key);
                    options.Add(skin);
                }
                Type vmType = module.GetType("Brainrot.BrainrotSkinSelectorVM");
                object viewModel = Activator.CreateInstance(vmType, BindingFlags.NonPublic | BindingFlags.Instance, null, new object[] { options }, null);
                var sync = vmType.GetMethod("Sync", BindingFlags.NonPublic | BindingFlags.Instance);
                sync.Invoke(viewModel, new object[] { player });
                var selectorProperty = vmType.GetProperty("SkinSelector");
                object playerSelector = selectorProperty.GetValue(viewModel, null);
                var index = playerSelector.GetType().GetProperty("SelectedIndex");
                Check((int)index.GetValue(playerSelector, null) == 3, "Equipment dropdown initializes from the selected hero's saved skin");
                index.SetValue(playerSelector, 1, null);
                sync.Invoke(viewModel, new object[] { companion });
                Check((int)index.GetValue(selectorProperty.GetValue(viewModel, null), null) == 2 &&
                    (string)select.Invoke(null, new object[] { player }) == "shrek" &&
                    (string)select.Invoke(null, new object[] { companion }) == "mike",
                    "Switching equipment-screen characters cannot copy one hero's dropdown choice to another");
                index.SetValue(selectorProperty.GetValue(viewModel, null), 0, null);
                Check(select.Invoke(null, new object[] { companion }) == null,
                    "Selecting Default appearance removes the current companion's cosmetic override");
                skins.GetMethod("Reset", Hidden).Invoke(null, null);
                sync.Invoke(viewModel, new object[] { companion });
                Check((int)index.GetValue(selectorProperty.GetValue(viewModel, null), null) == 2,
                    "The actual selector view model reflects inventory Reset without changing heroes");

                var visible = vmType.GetProperty("IsVisible");
                sync.Invoke(viewModel, new object[] { brother });
                Check((bool)visible.GetValue(viewModel, null),
                    "Nathanos can use the skin selector as a player-clan noble");
                index.SetValue(selectorProperty.GetValue(viewModel, null), 1, null);
                skins.GetMethod("Commit", Hidden).Invoke(null, null);
                skins.GetMethod("End", Hidden).Invoke(null, null);
                Check((string)select.Invoke(null, new object[] { brother }) == "shrek" &&
                    (string)select.Invoke(null, new object[] { player }) == "luigi" &&
                    (string)select.Invoke(null, new object[] { companion }) == "mike",
                    "The player-clan noble's confirmed skin choice remains separate from other heroes");
                sync.Invoke(viewModel, new object[] { outsider });
                Check(!(bool)visible.GetValue(viewModel, null), "A noble from another clan has no skin selector");
                ((TaleWorlds.Library.ViewModel)viewModel).OnFinalize();
                RunAutomaticSkinChecks(player, companion, brother, outsider, mocks);
            }
            finally
            {
                FailSkinSave = false;
                SkinFixtureDirectory = null;
                mocks.UnpatchAll(mocks.Id);
                prefsField.SetValue(null, previousPrefs);
                pendingField.SetValue(null, previousPending);
                setCampaign.Invoke(null, new object[] { previousCampaign });
                gameField.SetValue(null, previousGame);
            }

            var visualGetter = AccessTools.Method(Renderer, "GetVisualEquipment");
            var bodyCalls = PatchProcessor.GetOriginalInstructions(visualGetter);
            Check(!bodyCalls.Any(code => code.operand is MethodInfo && new[] { "set_SpawnEquipment", "UpdateSpawnEquipmentAndRefreshVisuals", "UpdateAgentProperties", "SetSkeleton", "ClearAllWeaponMeshes", "ClearVisualComponents", "GetUninitializedObject" }.Contains(((MethodInfo)code.operand).Name)),
                "Visual equipment resolution never clears live components or writes combat equipment");
            var skinBuilder = AccessTools.DeclaredMethod(typeof(Agent), "AddSkinMeshes", new[] { typeof(bool), typeof(bool), typeof(int) });
            var missionScreen = AccessTools.TypeByName("TaleWorlds.MountAndBlade.View.Screens.MissionScreen");
            var armorBuilder = AccessTools.DeclaredMethod(missionScreen, "TaleWorlds.MountAndBlade.IMissionListener.OnEquipItemsFromSpawnEquipment");
            var spawnGetter = AccessTools.PropertyGetter(typeof(Agent), "SpawnEquipment");
            var rewrite = Renderer.GetMethod("RewriteEquipmentReads", Hidden);
            var skinOriginal = PatchProcessor.GetOriginalInstructions(skinBuilder);
            var armorOriginal = PatchProcessor.GetOriginalInstructions(armorBuilder);
            var skinRewritten = ((IEnumerable<CodeInstruction>)rewrite.Invoke(null, new object[] { skinOriginal, false })).ToList();
            var armorRewritten = ((IEnumerable<CodeInstruction>)rewrite.Invoke(null, new object[] { armorOriginal, true })).ToList();
            Check(skinRewritten.Count(code => code.Calls(visualGetter)) == skinOriginal.Count(code => code.Calls(spawnGetter)) &&
                !skinRewritten.Any(code => code.Calls(spawnGetter)),
                "Native skin generation reads the visual clone for coverage without changing its lifecycle");
            Check(armorRewritten.Count(code => code.Calls(visualGetter)) == armorOriginal.Count(code => code.Calls(spawnGetter)) - 1 &&
                armorRewritten.Count(code => code.Calls(spawnGetter)) == 1 &&
                armorRewritten.Last(code => code.Calls(spawnGetter) || code.Calls(visualGetter)).Calls(spawnGetter),
                "Native armor rendering uses the costume while its final armor-material read stays native");
            Check(armorOriginal.Count == armorRewritten.Count && skinOriginal.Count == skinRewritten.Count,
                "Rendering patches preserve all native instructions except the intended equipment calls");
            bool unknownPatternRejected = false;
            try { rewrite.Invoke(null, new object[] { new[] { new CodeInstruction(System.Reflection.Emit.OpCodes.Ret) }, true }); }
            catch (TargetInvocationException error) { unknownPatternRejected = error.InnerException is MissingMethodException; }
            Check(unknownPatternRejected, "An unrecognized native rendering pattern is rejected instead of silently patched");
            var getterPatches = Harmony.GetPatchInfo(spawnGetter);
            Check(getterPatches == null || !getterPatches.Owners.Contains("Brainrot.MissionVisuals"),
                "The real Agent.SpawnEquipment getter is never patched globally");
            var nativeEquip = AccessTools.DeclaredMethod(typeof(Agent), "EquipItemsFromSpawnEquipment",
                new[] { typeof(bool), typeof(bool), typeof(bool), typeof(int) });
            var equipPatches = Harmony.GetPatchInfo(nativeEquip);
            Check(!equipPatches.Postfixes.Any(patch => patch.owner == "Brainrot.HeroSkinSelector"),
                "The crashing post-equipment body rebuild callback is absent");
            var beginCalls = PatchProcessor.GetOriginalInstructions(AccessTools.Method(Renderer, "BeginEquipment"));
            Check(beginCalls.Any(code => code.Calls(AccessTools.Method(typeof(Agent), "SetCapeClothSimulator"))),
                "Native equipment reconstruction drops the prior managed cape simulator reference");
            var movie = new XmlDocument(); movie.Load(Path.Combine(Path.GetDirectoryName(Path.GetDirectoryName(Path.GetDirectoryName(module.Location))), "GUI", "Prefabs", "BrainrotSkinSelector.xml"));
            Check(movie.SelectSingleNode("//AnimatedDropdownWidget[@DataSource='{SkinSelector}']") != null,
                "Selector movie binds the native dropdown to the available skin list");
            Check(movie.SelectSingleNode("//Widget[@IsVisible='@IsVisible' and @MarginTop='230']") != null,
                "Skin selector is positioned below the inventory mode controls");
        }
        finally
        {
            foreach (string file in Directory.GetFiles(directory)) File.Delete(file);
            Directory.Delete(directory);
        }
    }

    private static void RunAutomaticSkinChecks(Hero player, Hero companion, Hero brother, Hero outsider, Harmony mocks)
    {
        Type skins = Preview.Assembly.GetType("Brainrot.BrainrotHeroSkins", true);
        Type store = Preview.Assembly.GetType("Brainrot.HeroSkinPreferences", true);
        var preferences = AccessTools.Field(skins, "preferences");
        var assignedField = store.GetField("Automatic");
        var load = store.GetMethod("Load", Hidden);
        string campaignId = (string)store.GetField("CampaignId").GetValue(preferences.GetValue(null));
        string legacy = (string)store.GetMethod("FilePath", Hidden).Invoke(null, new object[] { SkinFixtureDirectory, "legacy" });
        File.WriteAllText(legacy, "{\"Version\":1,\"CampaignId\":\"legacy\",\"Heroes\":[{\"Key\":\"nathanos\",\"Value\":\"mike\"}]}");
        var migrated = load.Invoke(null, new object[] { SkinFixtureDirectory, "legacy" });
        Check(((Dictionary<string, string>)assignedField.GetValue(migrated)).Count == 0 &&
            ((Dictionary<string, string>)store.GetField("Heroes").GetValue(migrated))["nathanos"] == "mike",
            "Existing preference files open with their manual skins and an empty automatic roster");

        var previousManager = MBObjectManager.Instance;
        var manager = MBObjectManager.Init();
        try
        {
            mocks.Patch(AccessTools.DeclaredMethod(Preview, "TryProbeMesh"),
                prefix: new HarmonyMethod(typeof(BrainrotPreviewChecks), "MeshProbeFixture"));
            manager.RegisterType<ItemObject>("Item", "Items", 2);
            foreach (string id in new[] { "Uganda_Knuckles", "goku", "steve" })
            {
                var costume = new ItemObject(id + "_body_armor");
                AccessTools.PropertySetter(typeof(ItemObject), "ItemComponent").Invoke(costume, new object[] { new ArmorComponent(costume) });
                AccessTools.PropertySetter(typeof(ItemObject), "MultiMeshName").Invoke(costume, new object[] { id });
                manager.RegisterObject(costume);
            }
            var culture = (CultureObject)FormatterServices.GetUninitializedObject(typeof(CultureObject));
            var regularRoot = new CharacterObject { StringId = "khuzait_nomad" };
            var nobleRoot = new CharacterObject { StringId = "khuzait_noble_son" };
            AccessTools.PropertySetter(typeof(CultureObject), "BasicTroop").Invoke(culture, new object[] { regularRoot });
            AccessTools.PropertySetter(typeof(CultureObject), "EliteBasicTroop").Invoke(culture, new object[] { nobleRoot });
            var otherCulture = (CultureObject)FormatterServices.GetUninitializedObject(typeof(CultureObject));
            AccessTools.PropertySetter(typeof(CultureObject), "BasicTroop").Invoke(otherCulture,
                new object[] { new CharacterObject { StringId = "vlandian_recruit" } });

            var heroOccupation = AccessTools.PropertySetter(typeof(Hero), "Occupation");
            heroOccupation.Invoke(brother, new object[] { Occupation.Lord });
            heroOccupation.Invoke(outsider, new object[] { Occupation.Lord });
            heroOccupation.Invoke(companion, new object[] { Occupation.Wanderer });
            brother.Culture = culture;
            outsider.Culture = culture;
            companion.Culture = otherCulture;
            var wanderer = (Hero)FormatterServices.GetUninitializedObject(typeof(Hero));
            wanderer.StringId = "unrecruited_wanderer";
            wanderer.Culture = culture;
            heroOccupation.Invoke(wanderer, new object[] { Occupation.Wanderer });
            var notable = (Hero)FormatterServices.GetUninitializedObject(typeof(Hero));
            notable.StringId = "town_notable";
            notable.Culture = otherCulture;
            heroOccupation.Invoke(notable, new object[] { Occupation.Artisan });

            var pool = (List<string>)AccessTools.DeclaredMethod(skins, "BuildCultureSkins").Invoke(null, new object[] { culture });
            Check(pool.SequenceEqual(new[] { "Uganda_Knuckles", "goku" }),
                "Both native trees contribute skins and another culture's skin is excluded");
            AliveHeroFixtures = new TaleWorlds.Library.MBReadOnlyList<Hero>(new[] { player, companion, brother, outsider, wanderer, notable });
            mocks.Patch(AccessTools.PropertyGetter(typeof(Hero), "AllAliveHeroes"),
                prefix: new HarmonyMethod(typeof(BrainrotPreviewChecks), "GetAliveHeroFixtures"));
            skins.GetMethod("InitializeCampaign", Hidden).Invoke(null, null);
            var initial = load.Invoke(null, new object[] { SkinFixtureDirectory, campaignId });
            var assignments = (Dictionary<string, string>)assignedField.GetValue(initial);
            Check(assignments.Count == 5 && assignments.ContainsKey(brother.StringId) &&
                assignments.ContainsKey(outsider.StringId) && pool.Contains(assignments[wanderer.StringId]) &&
                assignments[notable.StringId] == "steve",
                "Campaign initialization assigns nobles, unrecruited wanderers, companions and notables");
            var select = skins.GetMethod("Selection", Hidden);
            string outsiderSkin = (string)select.Invoke(null, new object[] { outsider });
            var automatic = skins.GetMethod("AutomaticSelection", Hidden);
            string brotherSkin = (string)automatic.Invoke(null, new object[] { brother });
            Check(pool.Contains(outsiderSkin) && pool.Contains(brotherSkin) &&
                (string)automatic.Invoke(null, new object[] { companion }) == "steve" &&
                (string)select.Invoke(null, new object[] { companion }) == "mike",
                "Culture-specific automatic skins preserve a companion's manual choice");
            Check((string)select.Invoke(null, new object[] { brother }) == "shrek",
                "An existing manual choice takes priority over the new automatic assignment");
            var wandererCharacter = new CharacterObject { StringId = wanderer.StringId };
            AccessTools.PropertySetter(typeof(CharacterObject), "HeroObject").Invoke(wandererCharacter, new object[] { wanderer });
            var campaignFactory = AccessTools.DeclaredMethod(typeof(CampaignUIHelper), "GetCharacterCode");
            var updatePortrait = AccessTools.DeclaredMethod(Portraits, "AfterCampaignHeroCode");
            CharacterCode nativePortrait = CharacterCode.CreateFrom(new Equipment().CalculateEquipmentCode(),
                BodyProperties.Default, false, true, 123u, 456u, FormationClass.Infantry, 0);
            object[] portraitArguments = { wandererCharacter, campaignFactory, nativePortrait };
            updatePortrait.Invoke(null, portraitArguments);
            var tavernPortrait = (CharacterCode)portraitArguments[2];
            Check(tavernPortrait.Code != nativePortrait.Code &&
                tavernPortrait.CalculateEquipment()[EquipmentIndex.Body].Item.StringId == assignments[wanderer.StringId] + "_body_armor",
                "An unrecruited wanderer uses the saved hero skin in the tavern portrait");
            AccessTools.Field(typeof(Hero), "_companionOf").SetValue(wanderer, Clan.PlayerClan);
            Check((string)select.Invoke(null, new object[] { wanderer }) == assignments[wanderer.StringId],
                "A tavern wanderer keeps the same skin after joining the player's clan");
            var mercenary = new CharacterObject { StringId = "test_unmapped_mercenary" };
            AccessTools.Field(typeof(CharacterObject), "_occupation").SetValue(mercenary, Occupation.Mercenary);
            object[] hireLookup = { mercenary, null, false, null };
            Check((bool)AccessTools.DeclaredMethod(Preview, "TryGetTroopReplacement").Invoke(null, hireLookup) &&
                (string)hireLookup[1] == "shrek_body_armor",
                "Tavern mercenary troops continue to use the Shrek fallback");

            var newNoble = (Hero)FormatterServices.GetUninitializedObject(typeof(Hero));
            newNoble.StringId = "new_noble";
            newNoble.Culture = otherCulture;
            heroOccupation.Invoke(newNoble, new object[] { Occupation.Lord });
            Check((string)select.Invoke(null, new object[] { newNoble }) == "steve",
                "New nobles receive a skin from their own culture when first encountered");

            var heroCharacter = new CharacterObject();
            AccessTools.PropertySetter(typeof(CharacterObject), "HeroObject").Invoke(heroCharacter, new object[] { outsider });
            object[] lookup = { heroCharacter, null };
            Check((bool)skins.GetMethod("TryGetItem", Hidden).Invoke(null, lookup) &&
                ((ItemObject)lookup[1]).StringId == outsiderSkin + "_body_armor",
                "External nobles resolve their automatic costume through the shared renderer lookup");
            var conversationGear = new Equipment();
            var conversationArmor = new ItemObject("conversation_armor");
            var conversationWeapon = new ItemObject("conversation_weapon");
            conversationGear[EquipmentIndex.Body] = new EquipmentElement(conversationArmor);
            conversationGear[EquipmentIndex.WeaponItemBeginSlot] = new EquipmentElement(conversationWeapon);
            var getMapEquipment = AccessTools.DeclaredMethod(MapVisuals, "GetLeaderVisualEquipment");
            var conversationVisual = (Equipment)getMapEquipment.Invoke(null, new object[] { conversationGear, heroCharacter, true });
            Check(ReferenceEquals(conversationVisual[EquipmentIndex.Body].Item, lookup[1]) &&
                ReferenceEquals(conversationVisual[EquipmentIndex.WeaponItemBeginSlot].Item, conversationWeapon) &&
                ReferenceEquals(conversationGear[EquipmentIndex.Body].Item, conversationArmor),
                "Map conversations use the assigned noble costume while preserving the original outfit and weapon");
            Check(ReferenceEquals(getMapEquipment.Invoke(null, new object[] { conversationGear, new CharacterObject(), true }),
                conversationGear), "Map conversations keep native equipment when the speaker has no assigned skin");
            var horse = new ItemObject("map_horse");
            var harness = new ItemObject("map_harness");
            conversationGear[EquipmentIndex.Horse] = new EquipmentElement(horse);
            conversationGear[EquipmentIndex.HorseHarness] = new EquipmentElement(harness);
            var riderVisual = (Equipment)getMapEquipment.Invoke(null, new object[] { conversationGear, heroCharacter, false });
            Check(ReferenceEquals(riderVisual[EquipmentIndex.Body].Item, lookup[1]) &&
                ReferenceEquals(riderVisual[EquipmentIndex.Horse].Item, horse) &&
                ReferenceEquals(riderVisual[EquipmentIndex.HorseHarness].Item, harness) &&
                ReferenceEquals(conversationGear[EquipmentIndex.Body].Item, conversationArmor),
                "The campaign map rider uses the noble's skin and keeps the native horse and harness");

            var recovered = load.Invoke(null, new object[] { SkinFixtureDirectory, campaignId });
            preferences.SetValue(null, recovered);
            outsider.Culture = otherCulture;
            Check((string)select.Invoke(null, new object[] { outsider }) == outsiderSkin &&
                (string)select.Invoke(null, new object[] { wanderer }) == assignments[wanderer.StringId],
                "Noble and wanderer assignments survive reloading");

            Type skinType = skins.GetNestedType("Skin", BindingFlags.NonPublic);
            var options = (IList)Activator.CreateInstance(typeof(List<>).MakeGenericType(skinType));
            foreach (string id in new[] { "mike", "goku", "Uganda_Knuckles" })
            {
                object skin = Activator.CreateInstance(skinType, true);
                AccessTools.Field(skinType, "Id").SetValue(skin, id);
                AccessTools.Field(skinType, "Name").SetValue(skin, id);
                options.Add(skin);
            }
            Type vmType = Preview.Assembly.GetType("Brainrot.BrainrotSkinSelectorVM", true);
            var view = (Brainrot.BrainrotSkinSelectorVM)Activator.CreateInstance(vmType,
                BindingFlags.NonPublic | BindingFlags.Instance, null, new object[] { options }, null);
            skins.GetMethod("Begin", Hidden).Invoke(null, null);
            vmType.GetMethod("Sync", BindingFlags.NonPublic | BindingFlags.Instance).Invoke(view, new object[] { brother });
            Check(view.IsVisible && view.SkinSelector.ItemList.Count == 5, "Clan nobles have automatic and manual inventory options");
            view.SkinSelector.SelectedIndex = 1;
            Check((string)select.Invoke(null, new object[] { brother }) == brotherSkin,
                "Selecting Automatic restores the original noble skin during the inventory preview");
            view.SkinSelector.SelectedIndex = 0;
            Check(select.Invoke(null, new object[] { brother }) == null, "Default appearance still shows native equipment");
            view.SkinSelector.SelectedIndex = 2;
            skins.GetMethod("Commit", Hidden).Invoke(null, null);
            skins.GetMethod("End", Hidden).Invoke(null, null);
            recovered = load.Invoke(null, new object[] { SkinFixtureDirectory, campaignId });
            preferences.SetValue(null, recovered);
            Check((string)select.Invoke(null, new object[] { brother }) == "mike" &&
                (string)automatic.Invoke(null, new object[] { brother }) == brotherSkin &&
                (string)select.Invoke(null, new object[] { player }) == "luigi" &&
                (string)select.Invoke(null, new object[] { companion }) == "mike",
                "A confirmed clan override and the original automatic assignment both survive reloading");
            view.OnFinalize();
            RunMapRiderRefreshCheck(player, conversationGear, skins);
            RunWeddingChecks(heroCharacter, outsiderSkin);
        }
        finally
        {
            AliveHeroFixtures = null;
            AccessTools.PropertySetter(typeof(MBObjectManager), "Instance").Invoke(null, new object[] { previousManager });
            ((IDictionary)AccessTools.Field(skins, "CultureSkins").GetValue(null)).Clear();
            AccessTools.Field(skins, "sharedSkins").SetValue(null, null);
        }
    }

    private static void RunWeddingChecks(CharacterObject spouse, string spouseSkin)
    {
        var ceremonialEquipment = new Equipment();
        var nativeClothes = new ItemObject("wedding_clothes");
        ceremonialEquipment[EquipmentIndex.Body] = new EquipmentElement(nativeClothes);
        var body = new BodyProperties(new DynamicBodyProperties(30, 0.5f, 0.4f), default(StaticBodyProperties));
        var officiant = new CharacterObject { StringId = "cutscene_monk" };
        var cast = new[]
        {
            new SceneNotificationData.SceneNotificationCharacter(CharacterObject.PlayerCharacter, ceremonialEquipment),
            new SceneNotificationData.SceneNotificationCharacter(spouse, ceremonialEquipment, body, true, 123u, 456u, false),
            new SceneNotificationData.SceneNotificationCharacter(officiant, ceremonialEquipment),
            new SceneNotificationData.SceneNotificationCharacter(spouse, ceremonialEquipment),
            default(SceneNotificationData.SceneNotificationCharacter)
        };

        AccessTools.DeclaredMethod(WeddingPreview, "ApplyWeddingSkins").Invoke(null, new object[] { cast });
        Check(cast[0].OverriddenEquipment[EquipmentIndex.Body].Item.StringId == "goku_body_armor" &&
            cast[1].OverriddenEquipment[EquipmentIndex.Body].Item.StringId == spouseSkin + "_body_armor" &&
            cast[3].OverriddenEquipment[EquipmentIndex.Body].Item.StringId == spouseSkin + "_body_armor",
            "Wedding characters use their selected or automatic hero skins");
        Check(ReferenceEquals(ceremonialEquipment[EquipmentIndex.Body].Item, nativeClothes) &&
            cast[1].OverriddenEquipment[EquipmentIndex.WeaponItemBeginSlot].IsEmpty &&
            ReferenceEquals(cast[1].Character, spouse) && cast[1].OverriddenBodyProperties.Equals(body) &&
            cast[1].UseCivilianEquipment && cast[1].CustomColor1 == 123u && cast[1].CustomColor2 == 456u &&
            !cast[1].UseHorse, "The wedding override makes only a visual equipment copy and preserves ceremony data");
        Check(ReferenceEquals(cast[2].Character, officiant) && ReferenceEquals(cast[2].OverriddenEquipment, ceremonialEquipment) &&
            cast[4].Character == null, "The officiant and unfilled wedding roles keep their scene data");
    }

    private static void RunHiddenMountChecks()
    {
        var applies = HiddenMount.GetMethod("AppliesTo", Hidden);
        var faris = new CharacterObject { StringId = "aserai_vanguard_faris" };
        var otherTroop = new CharacterObject { StringId = "aserai_veteran_faris" };
        var generatedFaris = new CharacterObject { StringId = "generated_faris" };
        AccessTools.Field(typeof(CharacterObject), "_originCharacter").SetValue(generatedFaris, faris);
        var hero = new CharacterObject { StringId = faris.StringId };
        AccessTools.PropertySetter(typeof(CharacterObject), "HeroObject").Invoke(hero,
            new object[] { FormatterServices.GetUninitializedObject(typeof(Hero)) });
        Check((bool)applies.Invoke(null, new object[] { faris }) &&
            (bool)applies.Invoke(null, new object[] { generatedFaris }) &&
            !(bool)applies.Invoke(null, new object[] { otherTroop }) &&
            !(bool)applies.Invoke(null, new object[] { hero }),
            "Horse visibility follows the Vanguard Faris troop identity, including generated copies");

        var updateHorse = AccessTools.DeclaredMethod(HiddenMount, "UpdateHorse");
        var restoreHorse = AccessTools.DeclaredMethod(HiddenMount, "RestoreHorse");
        var setVisible = AccessTools.DeclaredMethod(typeof(MBAgentVisuals), "SetVisible");
        Check(PatchProcessor.GetOriginalInstructions(updateHorse).Any(code => code.Calls(AccessTools.PropertyGetter(typeof(Agent), "RiderAgent"))) &&
            PatchProcessor.GetOriginalInstructions(updateHorse).Any(code => code.Calls(setVisible)) &&
            PatchProcessor.GetOriginalInstructions(restoreHorse).Any(code => code.Calls(setVisible)),
            "The battle hook checks the current rider and writes only the mount's render visibility");
        Check(new[] { "OnDismount", "OnAgentRemoved", "OnComponentRemoved" }.All(callback =>
            PatchProcessor.GetOriginalInstructions(AccessTools.DeclaredMethod(HiddenMount, callback))
                .Any(code => code.Calls(restoreHorse))),
            "Dismounting or removing the rider restores the horse's visibility");

        var showMount = AccessTools.DeclaredMethod(Preview, "ShouldShowMount");
        var tick = AccessTools.DeclaredMethod(typeof(CharacterTableau), "OnTick");
        Check(PatchProcessor.GetCurrentInstructions(tick).Count(code => code.Calls(showMount)) == 1 &&
            !(bool)showMount.Invoke(null, new object[] { true, faris.StringId }) &&
            (bool)showMount.Invoke(null, new object[] { true, otherTroop.StringId }) &&
            !(bool)showMount.Invoke(null, new object[] { false, otherTroop.StringId }),
            "Party and encyclopedia previews suppress only the flagged troop's horse");
        var mapParty = AccessTools.TypeByName("SandBox.View.Map.Visuals.MobilePartyVisual");
        Check(new[] { "AddCharacterToPartyIcon", "OnStartup", "TickFadingState" }.All(name =>
            Harmony.GetPatchInfo(AccessTools.DeclaredMethod(mapParty, name)).Owners.Contains("Brainrot.CampaignMapVisuals")),
            "Campaign map creation and fade hooks keep the flagged rider's horse hidden");
    }

    private static void RunMapRiderRefreshCheck(Hero player, Equipment equipment, Type skins)
    {
        var mobileParty = (MobileParty)FormatterServices.GetUninitializedObject(typeof(MobileParty));
        var partyComponent = (LordPartyComponent)FormatterServices.GetUninitializedObject(typeof(LordPartyComponent));
        var party = (PartyBase)FormatterServices.GetUninitializedObject(typeof(PartyBase));
        var originalParty = player.PartyBelongedTo;
        var originalObjects = Campaign.Current.CampaignObjectManager;
        var objects = new CampaignObjectManager();
        objects.AliveHeroes.Add(player);
        AccessTools.DeclaredMethod(typeof(CampaignObjectManager), "InitializeManagerObjectLists").Invoke(objects, null);
        AccessTools.PropertySetter(typeof(Campaign), "CampaignObjectManager").Invoke(Campaign.Current, new object[] { objects });
        AccessTools.Field(typeof(LordPartyComponent), "_leader").SetValue(partyComponent, player);
        AccessTools.Field(typeof(MobileParty), "_partyComponent").SetValue(mobileParty, partyComponent);
        AccessTools.PropertySetter(typeof(MobileParty), "Party").Invoke(mobileParty, new object[] { party });
        AccessTools.Field(typeof(Hero), "_partyBelongedTo").SetValue(player, mobileParty);
        try
        {
            skins.GetMethod("Begin", Hidden).Invoke(null, null);
            skins.GetMethod("Choose", Hidden).Invoke(null, new object[] { player, "goku" });
            Check(!party.IsVisualDirty, "A pending inventory choice leaves the current map figure intact");
            skins.GetMethod("Commit", Hidden).Invoke(null, null);
            skins.GetMethod("End", Hidden).Invoke(null, null);
            Check(party.IsVisualDirty, "Confirming the player skin queues the native map figure refresh");
            var rider = (Equipment)AccessTools.DeclaredMethod(MapVisuals, "GetLeaderVisualEquipment").Invoke(null,
                new object[] { equipment, CharacterObject.PlayerCharacter, false });
            Check(rider[EquipmentIndex.Body].Item.StringId == "goku_body_armor" &&
                ReferenceEquals(rider[EquipmentIndex.Horse].Item, equipment[EquipmentIndex.Horse].Item),
                "The refreshed player rider uses the confirmed costume and keeps the same horse");
        }
        finally
        {
            AccessTools.Field(typeof(Hero), "_partyBelongedTo").SetValue(player, originalParty);
            AccessTools.PropertySetter(typeof(Campaign), "CampaignObjectManager").Invoke(Campaign.Current, new object[] { originalObjects });
        }
    }

    private static bool AdultMaturity(ref BodyMeshMaturityType __result)
    {
        __result = BodyMeshMaturityType.Adult;
        return false;
    }

    private static bool MeshProbeFixture(out string result, ref bool __result)
    {
        result = "fixture mesh";
        __result = true;
        return false;
    }

    private static bool RecruitPortraitFixture(ref CharacterCode __result)
    {
        __result = NativeRecruitmentPortrait;
        return false;
    }

    private static void RunTroopScreenChecks()
    {
        var pageConstructor = typeof(EncyclopediaUnitPageVM).GetConstructors().Single();
        var equipmentChange = AccessTools.DeclaredMethod(typeof(EncyclopediaUnitPageVM), "OnEquipmentSetChange");
        var fillPreview = AccessTools.DeclaredMethod(EncyclopediaPreview, "FillPreview");
        var recruitConstructor = typeof(RecruitVolunteerTroopVM).GetConstructors().Single();
        var createPortrait = AccessTools.DeclaredMethod(Portraits, "CreateRecruitmentPortrait");
        Check(PatchProcessor.GetCurrentInstructions(pageConstructor).Any(code => code.Calls(fillPreview)) &&
            PatchProcessor.GetCurrentInstructions(equipmentChange).Any(code =>
                code.Calls(AccessTools.DeclaredMethod(EncyclopediaPreview, "SetPreviewEquipment"))),
            "The troop page routes its initial preview and equipment changes through Brainrot");
        Check(PatchProcessor.GetCurrentInstructions(recruitConstructor).Any(code => code.Calls(createPortrait)),
            "Recruitment cards route their portrait through Brainrot before creating the image identifier");

        var previousManager = MBObjectManager.Instance;
        var manager = MBObjectManager.Init();
        var mocks = new Harmony("Brainrot.PreviewChecks.TroopScreens");
        try
        {
            mocks.Patch(AccessTools.DeclaredMethod(typeof(TaleWorlds.Core.FaceGen), "GetMaturityTypeWithAge"),
                prefix: new HarmonyMethod(typeof(BrainrotPreviewChecks), "AdultMaturity"));
            mocks.Patch(AccessTools.DeclaredMethod(Preview, "TryProbeMesh"),
                prefix: new HarmonyMethod(typeof(BrainrotPreviewChecks), "MeshProbeFixture"));
            mocks.Patch(AccessTools.DeclaredMethod(typeof(CampaignUIHelper), "GetCharacterCode"),
                prefix: new HarmonyMethod(typeof(BrainrotPreviewChecks), "RecruitPortraitFixture"));

            manager.RegisterType<ItemObject>("Item", "Items", 2);
            var costume = new ItemObject("vector_body_armor");
            AccessTools.PropertySetter(typeof(ItemObject), "ItemComponent").Invoke(costume, new object[] { new ArmorComponent(costume) });
            AccessTools.PropertySetter(typeof(ItemObject), "MultiMeshName").Invoke(costume, new object[] { "vector" });
            manager.RegisterObject(costume);
            var fallback = new ItemObject("shrek_body_armor");
            AccessTools.PropertySetter(typeof(ItemObject), "ItemComponent").Invoke(fallback, new object[] { new ArmorComponent(fallback) });
            AccessTools.PropertySetter(typeof(ItemObject), "MultiMeshName").Invoke(fallback, new object[] { "shreknew" });
            manager.RegisterObject(fallback);
            var armor = manager.RegisterObject(new ItemObject("fixture_armor"));
            var weapon = manager.RegisterObject(new ItemObject("fixture_weapon"));
            var firstSet = new Equipment();
            firstSet[EquipmentIndex.Body] = new EquipmentElement(armor);
            var secondSet = firstSet.Clone(false);
            secondSet[EquipmentIndex.WeaponItemBeginSlot] = new EquipmentElement(weapon);

            var troop = new PreviewTroop("looter", firstSet);
            var view = new CharacterViewModel();
            fillPreview.Invoke(null, new object[] { view, troop, -1, null });
            var visual = Equipment.CreateFromEquipmentCode(view.EquipmentCode);
            Check(ReferenceEquals(visual[EquipmentIndex.Body].Item, costume) &&
                ReferenceEquals(firstSet[EquipmentIndex.Body].Item, armor),
                "Initial troop preview renders the costume while the original troop equipment stays intact");

            var page = (EncyclopediaUnitPageVM)FormatterServices.GetUninitializedObject(typeof(EncyclopediaUnitPageVM));
            page.UnitCharacter = view;
            AccessTools.Field(typeof(EncyclopediaUnitPageVM), "_equipmentSetTextObj").SetValue(page, new TextObject("{CURINDEX}/{COUNT}"));
            var selector = new SelectorVM<EncyclopediaUnitEquipmentSetSelectorItemVM>(0, null);
            selector.AddItem(new EncyclopediaUnitEquipmentSetSelectorItemVM(firstSet));
            selector.AddItem(new EncyclopediaUnitEquipmentSetSelectorItemVM(secondSet));
            foreach (int index in new[] { 0, 1, 0 })
            {
                selector.SelectedIndex = index;
                equipmentChange.Invoke(page, new object[] { selector });
                visual = Equipment.CreateFromEquipmentCode(view.EquipmentCode);
                Check(ReferenceEquals(visual[EquipmentIndex.Body].Item, costume) &&
                    ReferenceEquals(visual[EquipmentIndex.WeaponItemBeginSlot].Item, index == 1 ? weapon : null) &&
                    ReferenceEquals(page.CurrentSelectedEquipmentSet.EquipmentSet[EquipmentIndex.Body].Item, armor),
                    "Switching encyclopedia equipment sets preserves the costume, selected weapon and original equipment details");
            }

            var recruit = (CharacterObject)FormatterServices.GetUninitializedObject(typeof(CharacterObject));
            recruit.StringId = "looter";
            NativeRecruitmentPortrait = CharacterCode.CreateFrom(secondSet.CalculateEquipmentCode(), BodyProperties.Default,
                false, false, 0xFF123456u, 0xFF123456u, FormationClass.Infantry, 0);
            var portrait = (CharacterCode)createPortrait.Invoke(null, new object[] { recruit, false });
            Check(portrait.Code != NativeRecruitmentPortrait.Code && portrait.Color1 == NativeRecruitmentPortrait.Color1 &&
                ReferenceEquals(portrait.CalculateEquipment()[EquipmentIndex.Body].Item, costume) &&
                ReferenceEquals(portrait.CalculateEquipment()[EquipmentIndex.WeaponItemBeginSlot].Item, weapon),
                "Mapped recruitment portraits render the costume with a distinct cache key and preserve the recruit's colors and weapon");
            recruit.StringId = "unmapped_recruit_fixture";
            portrait = (CharacterCode)createPortrait.Invoke(null, new object[] { recruit, false });
            Check(ReferenceEquals(portrait.CalculateEquipment()[EquipmentIndex.Body].Item, fallback),
                "A new recruit without a catalog entry gets Shrek before the image is cached");

            fillPreview.Invoke(null, new object[] { view, new PreviewTroop(recruit.StringId, firstSet), -1, null });
            visual = Equipment.CreateFromEquipmentCode(view.EquipmentCode);
            Check(ReferenceEquals(visual[EquipmentIndex.Body].Item, fallback),
                "The troop tree initially uses Shrek for a troop without a catalog entry");
            selector.SelectedIndex = 1;
            equipmentChange.Invoke(page, new object[] { selector });
            visual = Equipment.CreateFromEquipmentCode(view.EquipmentCode);
            Check(ReferenceEquals(visual[EquipmentIndex.Body].Item, fallback) &&
                ReferenceEquals(visual[EquipmentIndex.WeaponItemBeginSlot].Item, weapon),
                "Changing equipment sets keeps Shrek and uses the correct new weapon");
        }
        finally
        {
            mocks.UnpatchAll(mocks.Id);
            NativeRecruitmentPortrait = null;
            AccessTools.PropertySetter(typeof(MBObjectManager), "Instance").Invoke(null, new object[] { previousManager });
        }
    }

    public static void Run()
    {
        var configType = Preview.Assembly.GetType("Brainrot.TroopReplacementConfig");
        var loadCatalog = configType.GetMethod("LoadCatalog", Hidden);
        var mappingsProperty = configType.GetProperty("Replacements");
        string moduleRoot = Path.GetFullPath(Path.Combine(Path.GetDirectoryName(Preview.Assembly.Location), "..", ".."));
        var catalog = new XmlDocument();
        catalog.Load(Path.Combine(moduleRoot, "ModuleData", "character_replacements.xml"));
        var loadedCatalog = configType.GetMethod("Load").Invoke(null, null);
        var liveMappings = (IReadOnlyDictionary<string, string>)mappingsProperty.GetValue(loadedCatalog, null);
        var entries = catalog.SelectNodes("/BrainrotCharacters/Character").Cast<XmlElement>().ToArray();
        var troopEntries = entries.Where(entry => !string.IsNullOrWhiteSpace(entry.GetAttribute("troop_id"))).ToArray();
        Check(liveMappings.Count == troopEntries.Length && troopEntries.All(entry =>
            liveMappings[entry.GetAttribute("troop_id")] == entry.GetAttribute("id") + "_body_armor"),
            "All current mappings load unchanged from the catalog beside the module assembly");

        var itemXml = new XmlDocument();
        itemXml.Load(Path.Combine(moduleRoot, "ModuleData", "meme_characters.xml"));
        var items = itemXml.SelectNodes("/Items/Item").Cast<XmlElement>()
            .ToDictionary(item => item.GetAttribute("id"), StringComparer.OrdinalIgnoreCase);
        Check(items[catalog.DocumentElement.GetAttribute("fallback_item")].GetAttribute("mesh") == "shreknew",
            "The configured troop fallback uses the imported shreknew mesh");
        foreach (var entry in entries)
        {
            string itemId = entry.GetAttribute("id") + "_body_armor";
            XmlElement item;
            if (!items.TryGetValue(itemId, out item) || item.GetAttribute("Type") != "BodyArmor" ||
                item.GetAttribute("mesh") != entry.GetAttribute("mesh"))
                throw new Exception("Missing or mismatched costume item " + itemId);
        }
        Check(true, "All catalog entries have a matching body armor item and mesh name");

        string fixtureDirectory = Path.Combine(Path.GetTempPath(), "BrainrotConfigChecks-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(fixtureDirectory);
        string fixturePath = Path.Combine(fixtureDirectory, "character_replacements.xml");
        string obsoletePath = Path.Combine(fixtureDirectory, "troop_replacements.xml");
        try
        {
            File.WriteAllText(obsoletePath, "<TroopReplacements><TroopReplacement troop_id='looter' visual_item_id='shrek_body_armor' /></TroopReplacements>");
            File.WriteAllText(fixturePath, "<BrainrotCharacters><Character id='mike' mesh='Longmicheal' troop_id='battanian_volunteer' /></BrainrotCharacters>");
            var reduced = (IReadOnlyDictionary<string, string>)mappingsProperty.GetValue(loadCatalog.Invoke(null, new object[] { fixturePath }), null);
            Check(reduced.Count == 1 && !reduced.ContainsKey("looter") && reduced["battanian_volunteer"] == "mike_body_armor",
                "Removing a catalog entry cannot resurrect its obsolete fallback mapping");
            File.WriteAllText(fixturePath, "<BrainrotCharacters>" +
                "<Character id='heavy' mesh='heavy' troop_id='heavy_troop' display_name=' TF2 Heavy ' />" +
                "<Character id='duplicate' mesh='other' troop_id='HEAVY_TROOP' display_name='Wrong name' />" +
                "<Character id='unnamed' mesh='other' troop_id='unnamed_troop' />" +
                "<Character id='blank' mesh='other' troop_id='blank_troop' display_name='  ' />" +
                "<Character id='invalid' troop_id='invalid_troop' display_name='Invalid' />" +
                "<Character id='hero_only' mesh='other' display_name='Hero skin only' />" +
                "</BrainrotCharacters>");
            var namedConfig = loadCatalog.Invoke(null, new object[] { fixturePath });
            var displayNames = (IReadOnlyDictionary<string, string>)configType.GetProperty("DisplayNames",
                BindingFlags.NonPublic | BindingFlags.Instance).GetValue(namedConfig, null);
            Check(displayNames.Count == 1 && displayNames["HEAVY_TROOP"] == "TF2 Heavy",
                "Duplicate, invalid, unnamed and hero-only catalog entries cannot supply a wrong troop name");
            File.WriteAllText(fixturePath, "<BrainrotCharacters />");
            var empty = (IReadOnlyDictionary<string, string>)mappingsProperty.GetValue(loadCatalog.Invoke(null, new object[] { fixturePath }), null);
            Check(empty.Count == 0, "An empty character catalog disables every replacement");

            var configField = AccessTools.Field(Preview.Assembly.GetType("Brainrot.BrainrotSubModule"), "replacementConfig");
            object previousConfig = configField.GetValue(null);
            try
            {
                var futureTroop = new CharacterObject { StringId = "new_troop" };
                var lookup = AccessTools.DeclaredMethod(Preview, "TryGetTroopReplacement");
                File.WriteAllText(fixturePath, "<BrainrotCharacters fallback_item='shrek_body_armor' />");
                configField.SetValue(null, loadCatalog.Invoke(null, new object[] { fixturePath }));
                object[] lookupArguments = { futureTroop, null, true, null };
                Check((bool)lookup.Invoke(null, lookupArguments) && (string)lookupArguments[1] == "shrek_body_armor",
                    "A future roster troop gets Shrek even with no explicit mappings");
                File.WriteAllText(fixturePath, "<BrainrotCharacters fallback_item='shrek_body_armor'>" +
                    "<Character id='new_skin' mesh='new_mesh' troop_id='new_troop' display_name='New Skin' />" +
                    "</BrainrotCharacters>");
                configField.SetValue(null, loadCatalog.Invoke(null, new object[] { fixturePath }));
                Check((bool)lookup.Invoke(null, lookupArguments) && (string)lookupArguments[1] == "new_skin_body_armor",
                    "Adding a troop mapping takes priority over Shrek after reloading the catalog");
            }
            finally
            {
                configField.SetValue(null, previousConfig);
            }
        }
        finally
        {
            File.Delete(fixturePath);
            File.Delete(obsoletePath);
            Directory.Delete(fixtureDirectory);
        }

        var source = new Equipment();
        for (int slot = 0; slot < 12; slot++)
        {
            source.AddEquipmentToSlotWithoutAgent((EquipmentIndex)slot,
                new EquipmentElement(new ItemObject("native_" + slot), new ItemModifier(),
                    new ItemObject("cosmetic_" + slot), slot == 0));
        }
        Equipment snapshot = source.Clone(false);
        var costume = new ItemObject("test_costume");
        var result = (Equipment)Preview.GetMethod("CreateVisualEquipment", Hidden).Invoke(null, new object[] { source, costume });
        Check(!ReferenceEquals(result, source), "Preview uses a separate equipment object");
        Check(ReferenceEquals(result[EquipmentIndex.Body].Item, costume), "Costume is used for the preview body");
        Check(result[EquipmentIndex.Body].CosmeticItem == null, "Native body cosmetic cannot override the costume");
        var cleared = new[] { EquipmentIndex.Head, EquipmentIndex.Cape, EquipmentIndex.Gloves, EquipmentIndex.Leg };
        Check(cleared.All(slot => result[slot].Item == null && result[slot].CosmeticItem == null),
            "Native head, cape, glove and leg visual layers are cleared");
        for (int slot = 0; slot < 12; slot++)
        {
            EquipmentElement before = snapshot[(EquipmentIndex)slot];
            EquipmentElement after = source[(EquipmentIndex)slot];
            if (!ReferenceEquals(before.Item, after.Item) || !ReferenceEquals(before.ItemModifier, after.ItemModifier) ||
                !ReferenceEquals(before.CosmeticItem, after.CosmeticItem) || before.IsQuestItem != after.IsQuestItem)
                throw new Exception("Native equipment changed in slot " + slot);
            if ((EquipmentIndex)slot != EquipmentIndex.Body && !cleared.Contains((EquipmentIndex)slot))
            {
                EquipmentElement visual = result[(EquipmentIndex)slot];
                if (!ReferenceEquals(before.Item, visual.Item) || !ReferenceEquals(before.ItemModifier, visual.ItemModifier) ||
                    !ReferenceEquals(before.CosmeticItem, visual.CosmeticItem) || before.IsQuestItem != visual.IsQuestItem)
                    throw new Exception("Preserved equipment changed in slot " + slot);
            }
        }
        Console.WriteLine("PASS: All native equipment slots remain unchanged");
        Console.WriteLine("PASS: Weapons, shields, mount equipment, modifiers, cosmetics and quest flags are preserved");

        var body = new BodyProperties(new DynamicBodyProperties(30, 0.5f, 0.4f), default(StaticBodyProperties));
        CharacterCode nativeCode = CharacterCode.CreateFrom(source.CalculateEquipmentCode(), body,
            true, false, 0xFFEEDDCCu, 0xFF112233u, FormationClass.Ranged, 1);
        string originalCode = nativeCode.Code;
        CharacterCode portraitCode = (CharacterCode)Portraits.GetMethod("CreatePortraitCode", Hidden)
            .Invoke(null, new object[] { nativeCode, result });
        Check(!ReferenceEquals(nativeCode, portraitCode) && nativeCode.Code == originalCode &&
            nativeCode.EquipmentCode == source.CalculateEquipmentCode(),
            "Portrait substitution creates a new code without changing the native image data");
        Check(portraitCode.EquipmentCode == result.CalculateEquipmentCode(),
            "Portrait equipment code contains the costume and the preserved native weapon slots");
        Check(portraitCode.BodyProperties.Equals(nativeCode.BodyProperties) &&
            portraitCode.IsFemale == nativeCode.IsFemale && portraitCode.IsHero == nativeCode.IsHero &&
            portraitCode.Color1 == nativeCode.Color1 && portraitCode.Color2 == nativeCode.Color2 &&
            portraitCode.FormationClass == nativeCode.FormationClass && portraitCode.Race == nativeCode.Race,
            "Portrait code preserves body properties, gender, hero flag, faction colors, formation and race");
        Check(new CharacterImageIdentifier(nativeCode).Id != new CharacterImageIdentifier(portraitCode).Id,
            "Meme portrait requests use a different image ID from cached vanilla portraits");
        var nativeThumbnail = new CharacterThumbnailCreationData(nativeCode, null, null, true, 128, 128);
        var memeThumbnail = new CharacterThumbnailCreationData(portraitCode, null, null, true, 128, 128);
        Check(nativeThumbnail.RenderId != memeThumbnail.RenderId && memeThumbnail.CharacterCode.EquipmentCode == result.CalculateEquipmentCode(),
            "Native thumbnail cache keys include the costume equipment before texture generation");

        var probe = Preview.GetMethod("TryProbeMesh", Hidden);
        var probeCalls = PatchProcessor.GetOriginalInstructions(probe);
        Check(probeCalls.Any(code => code.Calls(AccessTools.Method(typeof(MetaMesh), "GetCopy"))) &&
            !probeCalls.Any(code => code.Calls(AccessTools.Method(typeof(MetaMesh), "CreateMetaMesh"))),
            "Mesh validation loads an existing asset instead of creating an empty MetaMesh");

        var mocks = new Harmony("Brainrot.PreviewChecks.MockEngine");
        mocks.Patch(AccessTools.Method(Preview.Assembly.GetType("Brainrot.BrainrotPreviewLog"), "Write"),
            prefix: new HarmonyMethod(typeof(BrainrotPreviewChecks), "SuppressTestLog"));
        mocks.Patch(AccessTools.Method(typeof(MBAnimation), "GetNumActionCodes"),
            prefix: new HarmonyMethod(typeof(BrainrotPreviewChecks), "ActionCountPrefix"));
        mocks.Patch(AccessTools.Method(typeof(MBAnimation), "GetActionCodeWithName"),
            prefix: new HarmonyMethod(typeof(BrainrotPreviewChecks), "ActionLookupPrefix"));
        try
        {
            RunTroopNameChecks(troopEntries);
            SimulatedActionCount = 0;
            Preview.GetMethod("Install", Hidden).Invoke(null, null);
            EncyclopediaPreview.GetMethod("Install", Hidden).Invoke(null, null);
            MapVisuals.GetMethod("Install", Hidden).Invoke(null, null);
            WeddingPreview.GetMethod("Install", Hidden).Invoke(null, null);
            Portraits.GetMethod("Install", Hidden).Invoke(null, null);
            Selector.GetMethod("Install", Hidden).Invoke(null, null);
            Renderer.GetMethod("Install", Hidden).Invoke(null, null);
            Check(!Harmony.GetAllPatchedMethods().Any(method => Harmony.GetPatchInfo(method).Owners.Contains("Brainrot.PartyPreview")),
                "Empty native action table prevents every preview hook from being installed");
            Check(!Harmony.GetAllPatchedMethods().Any(method => Harmony.GetPatchInfo(method).Owners.Contains("Brainrot.EncyclopediaPreview")),
                "Encyclopedia preview hooks wait for the native preview readiness checks");
            Check(!Harmony.GetAllPatchedMethods().Any(method => Harmony.GetPatchInfo(method).Owners.Contains("Brainrot.CampaignMapVisuals")),
                "Campaign map visual hooks wait for the native preview readiness checks");
            Check(!Harmony.GetAllPatchedMethods().Any(method => Harmony.GetPatchInfo(method).Owners.Contains("Brainrot.WeddingPreview")),
                "Wedding appearance hooks wait for the native preview readiness checks");
            Check(!Harmony.GetAllPatchedMethods().Any(method => Harmony.GetPatchInfo(method).Owners.Contains("Brainrot.TroopPortraits")),
                "Portrait hooks also wait for the preview startup readiness checks");
            Check(!Harmony.GetAllPatchedMethods().Any(method => Harmony.GetPatchInfo(method).Owners.Contains("Brainrot.HeroSkinSelector")),
                "Hero selector hooks wait for the same safe startup point");
            Check(!Harmony.GetAllPatchedMethods().Any(method => Harmony.GetPatchInfo(method).Owners.Contains("Brainrot.MissionVisuals")),
                "Mission rendering hooks also wait until native actions are ready");
            Check(EarlyActionLookups == 0, "Deferred installation never initializes action IDs against an empty table");
            SimulatedActionCount = 5000;
            Preview.GetMethod("Install", Hidden).Invoke(null, null);
            EncyclopediaPreview.GetMethod("Install", Hidden).Invoke(null, null);
            MapVisuals.GetMethod("Install", Hidden).Invoke(null, null);
            WeddingPreview.GetMethod("Install", Hidden).Invoke(null, null);
            Portraits.GetMethod("Install", Hidden).Invoke(null, null);
            Selector.GetMethod("Install", Hidden).Invoke(null, null);
            Renderer.GetMethod("Install", Hidden).Invoke(null, null);
            var cacheType = typeof(MBAnimation).Assembly.GetType("TaleWorlds.MountAndBlade.ActionIndexCache");
            object cachedIdle = cacheType.GetField("act_inventory_idle").GetValue(null);
            Check((int)cacheType.GetProperty("Index").GetValue(cachedIdle, null) == 7 && EarlyActionLookups == 0,
                "Inventory idle action is cached only after the native action table is ready");
            string[] names = { "InitializeAgentVisuals", "RefreshCharacterTableau", "SetCharStringID", "OnTick" };
            foreach (string name in names)
            {
                var target = AccessTools.DeclaredMethod(typeof(CharacterTableau), name);
                var patches = Harmony.GetPatchInfo(target);
                Check(patches != null && patches.Owners.Contains("Brainrot.PartyPreview"),
                    "Harmony installed the hook on the real " + name + " method");
            }
            var conversationLeader = AccessTools.DeclaredMethod(AccessTools.TypeByName("SandBox.View.Map.MapConversationTableau"),
                "SpawnOpponentLeader");
            var partyRider = AccessTools.DeclaredMethod(AccessTools.TypeByName("SandBox.View.SandBoxViewHelpers+MobilePartyVisualHelper"),
                "GetHumanAgentPartyVisual");
            var getLeaderGear = AccessTools.DeclaredMethod(MapVisuals, "GetLeaderVisualEquipment");
            foreach (var target in new[] { conversationLeader, partyRider })
            {
                var instructions = PatchProcessor.GetCurrentInstructions(target);
                int selectGear = instructions.FindIndex(code => code.Calls(getLeaderGear));
                Check(selectGear >= 3 &&
                    instructions[selectGear - 3].Calls(AccessTools.DeclaredMethod(typeof(Equipment), "Clone", new[] { typeof(bool) })) &&
                    instructions[selectGear + 1].IsStloc() &&
                    instructions.Count == PatchProcessor.GetOriginalInstructions(target).Count + 3,
                    "The campaign map uses the costume when building " + target.Name);
            }
            var bodyguard = AccessTools.DeclaredMethod(conversationLeader.DeclaringType, "SpawnOpponentBodyguardCharacter");
            Check(PatchProcessor.GetCurrentInstructions(bodyguard).Any(code => code.Calls(getLeaderGear)),
                "Campaign conversation bodyguards reach the troop appearance lookup");
            var weddingCast = AccessTools.DeclaredMethod(typeof(MarriageSceneNotificationItem), "GetSceneNotificationCharacters");
            Check(Harmony.GetPatchInfo(weddingCast).Postfixes.Any(patch => patch.owner == "Brainrot.WeddingPreview"),
                "The native wedding cinematic's character list uses the wedding appearance hook");

            var characterFactory = AccessTools.DeclaredMethod(typeof(CharacterCode), "CreateFrom",
                new[] { typeof(BasicCharacterObject), typeof(Equipment) });
            var partyFactory = AccessTools.DeclaredMethod(AccessTools.TypeByName(
                "TaleWorlds.CampaignSystem.ViewModelCollection.Party.PartyCharacterVM"), "GetCharacterCode");
            Check(Harmony.GetPatchInfo(characterFactory).Owners.Contains("Brainrot.TroopPortraits"),
                "Troop-tree portrait hook is installed on the shared native character-code factory");
            Check(Harmony.GetPatchInfo(partyFactory).Owners.Contains("Brainrot.TroopPortraits"),
                "Party list and upgrade portrait hook is installed on the actual party character-code factory");
            var heroFactory = AccessTools.DeclaredMethod(typeof(CampaignUIHelper), "GetCharacterCode");
            Check(Harmony.GetPatchInfo(heroFactory).Owners.Contains("Brainrot.TroopPortraits"),
                "Campaign hero portraits use the same appearance lookup as battle and tableau visuals");
            var screenType = AccessTools.TypeByName("SandBox.GauntletUI.GauntletInventoryScreen");
            var logicType = typeof(Campaign).Assembly.GetType("TaleWorlds.CampaignSystem.Inventory.InventoryLogic");
            foreach (var target in new[] { AccessTools.DeclaredMethod(screenType, "OnFrameTick"),
                AccessTools.DeclaredMethod(screenType, "OnFinalize"), AccessTools.DeclaredMethod(logicType, "DoneLogic"),
                AccessTools.DeclaredMethod(logicType, "Reset") })
                Check(Harmony.GetPatchInfo(target).Owners.Contains("Brainrot.HeroSkinSelector"), "Stage 7 native hook installed: " + target.Name);
            foreach (var target in new[] { AccessTools.DeclaredMethod(typeof(Agent), "AddSkinMeshes", new[] { typeof(bool), typeof(bool), typeof(int) }),
                AccessTools.DeclaredMethod(AccessTools.TypeByName("TaleWorlds.MountAndBlade.View.Screens.MissionScreen"),
                    "TaleWorlds.MountAndBlade.IMissionListener.OnEquipItemsFromSpawnEquipment"),
                AccessTools.DeclaredMethod(typeof(Agent), "EquipItemsFromSpawnEquipment", new[] { typeof(bool), typeof(bool), typeof(bool), typeof(int) }) })
                Check(Harmony.GetPatchInfo(target).Owners.Contains("Brainrot.MissionVisuals"), "Native mission rendering hook installed: " + target.Name);
            RunSkinChecks();
            RunTroopScreenChecks();
            RunHiddenMountChecks();
            var campaignVm = partyFactory.DeclaringType.Assembly;
            var unitVm = campaignVm.GetType("TaleWorlds.CampaignSystem.ViewModelCollection.Encyclopedia.Items.EncyclopediaUnitVM");
            var unitConstructor = unitVm.GetConstructors().Single();
            Check(PatchProcessor.GetOriginalInstructions(unitConstructor).Any(code => code.Calls(AccessTools.Method(
                typeof(CharacterCode), "CreateFrom", new[] { typeof(BasicCharacterObject) }))) &&
                PatchProcessor.GetOriginalInstructions(AccessTools.Method(typeof(CharacterCode), "CreateFrom",
                new[] { typeof(BasicCharacterObject) })).Any(code => code.Calls(characterFactory)),
                "Installed troop-tree nodes reach the patched character-code factory");

            var portraitPostfix = Portraits.GetMethod("AfterCharacterCode", Hidden);
            var hero = (BasicCharacterObject)FormatterServices.GetUninitializedObject(typeof(BasicCharacterObject));
            hero.StringId = "battanian_volunteer";
            AccessTools.Field(typeof(BasicCharacterObject), "_isBasicHero").SetValue(hero, true);
            var heroArguments = new object[] { hero, characterFactory, nativeCode };
            portraitPostfix.Invoke(null, heroArguments);
            Check(ReferenceEquals(heroArguments[2], nativeCode), "Unselected hero portraits retain native data even when their ID matches a troop mapping");

            var configField = AccessTools.Field(Preview.Assembly.GetType("Brainrot.BrainrotSubModule"), "replacementConfig");
            object savedConfig = configField.GetValue(null);
            try
            {
                configField.SetValue(null, Activator.CreateInstance(Preview.Assembly.GetType("Brainrot.TroopReplacementConfig")));
                var unmapped = (BasicCharacterObject)FormatterServices.GetUninitializedObject(typeof(BasicCharacterObject));
                unmapped.StringId = "unmapped_portrait_test";
                var unmappedArguments = new object[] { unmapped, characterFactory, nativeCode };
                portraitPostfix.Invoke(null, unmappedArguments);
                Check(ReferenceEquals(unmappedArguments[2], nativeCode), "Unmapped troop portraits retain the original code and cache identity");
            }
            finally
            {
                configField.SetValue(null, savedConfig);
            }

            var tableau = (CharacterTableau)FormatterServices.GetUninitializedObject(typeof(CharacterTableau));
            var field = AccessTools.Field(typeof(CharacterTableau), "_equipment");
            var idField = AccessTools.Field(typeof(CharacterTableau), "_charStringId");
            var dirtyField = AccessTools.Field(typeof(CharacterTableau), "_isVisualsDirty");
            field.SetValue(tableau, source);
            tableau.SetCharStringID("looter");
            Check((string)idField.GetValue(tableau) == "looter" && !(bool)dirtyField.GetValue(tableau),
                "Patched character selection preserves vanilla behavior outside Party Manager");
            var arguments = new object[] { tableau, AccessTools.DeclaredMethod(typeof(CharacterTableau), "InitializeAgentVisuals"), null };
            Preview.GetMethod("BeforeBuild", Hidden).Invoke(null, arguments);
            Check(arguments[2] == null && ReferenceEquals(field.GetValue(tableau), source),
                "Mapped troops receive no preview substitution outside Party Manager");
            var stateType = Preview.GetNestedType("PreviewBuild", BindingFlags.NonPublic);
            object state = Activator.CreateInstance(stateType, true);
            stateType.GetField("OriginalEquipment", BindingFlags.NonPublic | BindingFlags.Instance).SetValue(state, source);
            stateType.GetField("PreviewEquipment", BindingFlags.NonPublic | BindingFlags.Instance).SetValue(state, result);
            field.SetValue(tableau, result);
            var finish = Preview.GetMethod("FinishBuild", Hidden);
            var error = new InvalidOperationException("simulated native renderer failure");
            object returned = finish.Invoke(null, new object[] { tableau, state, error });
            Check(ReferenceEquals(field.GetValue(tableau), source), "Native equipment reference is restored after a renderer exception");
            Check(ReferenceEquals(returned, error), "Renderer exceptions retain their original identity");

            var newerEquipment = new Equipment();
            field.SetValue(tableau, newerEquipment);
            finish.Invoke(null, new object[] { tableau, state, null });
            Check(ReferenceEquals(field.GetValue(tableau), newerEquipment), "Restoration preserves a newer equipment assignment by another hook");
        }
        finally
        {
            WeddingPreview.GetMethod("Uninstall", Hidden).Invoke(null, null);
            MapVisuals.GetMethod("Uninstall", Hidden).Invoke(null, null);
            EncyclopediaPreview.GetMethod("Uninstall", Hidden).Invoke(null, null);
            Renderer.GetMethod("Uninstall", Hidden).Invoke(null, null);
            Selector.GetMethod("Uninstall", Hidden).Invoke(null, null);
            Portraits.GetMethod("Uninstall", Hidden).Invoke(null, null);
            Preview.GetMethod("Uninstall", Hidden).Invoke(null, null);
            mocks.UnpatchAll(mocks.Id);
        }
        Check(!Harmony.GetAllPatchedMethods().Any(method => Harmony.GetPatchInfo(method).Owners.Contains("Brainrot.PartyPreview")),
            "Unloading removes Brainrot preview hooks");
        Check(!Harmony.GetAllPatchedMethods().Any(method => Harmony.GetPatchInfo(method).Owners.Contains("Brainrot.EncyclopediaPreview")),
            "Unloading removes encyclopedia preview hooks");
        Check(!Harmony.GetAllPatchedMethods().Any(method => Harmony.GetPatchInfo(method).Owners.Contains("Brainrot.CampaignMapVisuals")),
            "Unloading removes campaign map visual hooks");
        Check(!Harmony.GetAllPatchedMethods().Any(method => Harmony.GetPatchInfo(method).Owners.Contains("Brainrot.WeddingPreview")),
            "Unloading removes the wedding appearance hook");
        Check(!Harmony.GetAllPatchedMethods().Any(method => Harmony.GetPatchInfo(method).Owners.Contains("Brainrot.TroopPortraits")),
            "Unloading removes Brainrot portrait hooks");
        Check(!Harmony.GetAllPatchedMethods().Any(method => Harmony.GetPatchInfo(method).Owners.Contains("Brainrot.HeroSkinSelector")),
            "Unloading removes the inventory selector hooks");
        Check(!Harmony.GetAllPatchedMethods().Any(method => Harmony.GetPatchInfo(method).Owners.Contains("Brainrot.MissionVisuals")),
            "Unloading removes the native mission rendering hooks");
    }
}
'@
    [BrainrotPreviewChecks]::Run()
}
finally {
    [AppDomain]::CurrentDomain.remove_AssemblyResolve($resolver)
}
