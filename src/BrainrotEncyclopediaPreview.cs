using System;
using System.Collections.Generic;
using System.Reflection;
using HarmonyLib;
using TaleWorlds.CampaignSystem.ViewModelCollection.Encyclopedia.Pages;
using TaleWorlds.Core;
using TaleWorlds.Core.ViewModelCollection;
using TaleWorlds.ObjectSystem;

namespace Brainrot
{
    internal static class BrainrotEncyclopediaPreview
    {
        private const string HarmonyId = "Brainrot.EncyclopediaPreview";
        private static Harmony harmony;
        private static FieldInfo viewEquipment;

        internal static void Install()
        {
            if (harmony != null || !BrainrotPartyPreview.IsInstalled) return;

            Type page = typeof(EncyclopediaUnitPageVM);
            viewEquipment = AccessTools.DeclaredField(typeof(CharacterViewModel), "_equipment")
                ?? throw new MissingFieldException("CharacterViewModel._equipment");
            harmony = new Harmony(HarmonyId);
            try
            {
                harmony.Patch(AccessTools.DeclaredConstructor(page, new[] { typeof(EncyclopediaPageArgs) }),
                    transpiler: new HarmonyMethod(typeof(BrainrotEncyclopediaPreview), nameof(ReplaceInitialFill)));
                harmony.Patch(AccessTools.DeclaredMethod(page, "OnEquipmentSetChange"),
                    transpiler: new HarmonyMethod(typeof(BrainrotEncyclopediaPreview), nameof(ReplaceEquipmentSelection)));
                BrainrotPreviewLog.Write("Encyclopedia troop previews installed for initial display and equipment set changes.");
            }
            catch
            {
                Uninstall();
                throw;
            }
        }

        internal static void Uninstall()
        {
            harmony?.UnpatchAll(HarmonyId);
            harmony = null;
        }

        private static IEnumerable<CodeInstruction> ReplaceInitialFill(IEnumerable<CodeInstruction> instructions)
        {
            return instructions.MethodReplacer(
                AccessTools.DeclaredMethod(typeof(CharacterViewModel), nameof(CharacterViewModel.FillFrom),
                    new[] { typeof(BasicCharacterObject), typeof(int), typeof(string) }),
                AccessTools.DeclaredMethod(typeof(BrainrotEncyclopediaPreview), nameof(FillPreview)));
        }

        private static IEnumerable<CodeInstruction> ReplaceEquipmentSelection(IEnumerable<CodeInstruction> instructions)
        {
            return instructions.MethodReplacer(
                AccessTools.DeclaredMethod(typeof(CharacterViewModel), nameof(CharacterViewModel.SetEquipment),
                    new[] { typeof(Equipment) }),
                AccessTools.DeclaredMethod(typeof(BrainrotEncyclopediaPreview), nameof(SetPreviewEquipment)));
        }

        private static void FillPreview(CharacterViewModel view, BasicCharacterObject character, int seed, string bannerCode)
        {
            view.FillFrom(character, seed, bannerCode);
            if (character.IsHero) return;

            var source = (Equipment)viewEquipment.GetValue(view);
            Equipment visual = GetPreviewEquipment(view.CharStringId, character, source);
            if (!ReferenceEquals(source, visual)) view.SetEquipment(visual);
        }

        private static void SetPreviewEquipment(CharacterViewModel view, Equipment equipment)
        {
            view.SetEquipment(GetPreviewEquipment(view.CharStringId, BrainrotHeroSkins.Character(view.CharStringId), equipment));
        }

        private static Equipment GetPreviewEquipment(string troopId, BasicCharacterObject character, Equipment source)
        {
            if (source == null || !BrainrotPartyPreview.TryGetTroopReplacement(character, out string itemId,
                rosterTroop: true, troopId: troopId)) return source;
            try
            {
                ItemObject item = MBObjectManager.Instance.GetObject<ItemObject>(itemId);
                if (item?.ArmorComponent != null && !string.IsNullOrWhiteSpace(item.MultiMeshName) &&
                    BrainrotPartyPreview.TryProbeMesh(item, out _))
                {
                    // Only the tableau uses this clone. The page's equipment set and its item list remain native.
                    return BrainrotPartyPreview.CreateVisualEquipment(source, item);
                }
            }
            catch (Exception error)
            {
                BrainrotPreviewLog.Write("Encyclopedia preview failed for " + troopId + ": " + error);
            }
            return source;
        }
    }
}
