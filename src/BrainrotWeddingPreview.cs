using System;
using HarmonyLib;
using TaleWorlds.CampaignSystem.SceneInformationPopupTypes;
using TaleWorlds.Core;
using static TaleWorlds.Core.SceneNotificationData;

namespace Brainrot
{
    internal static class BrainrotWeddingPreview
    {
        private const string HarmonyId = "Brainrot.WeddingPreview";
        private static Harmony harmony;

        internal static void Install()
        {
            if (harmony != null || !BrainrotPartyPreview.IsInstalled) return;

            var characters = AccessTools.DeclaredMethod(typeof(MarriageSceneNotificationItem),
                nameof(MarriageSceneNotificationItem.GetSceneNotificationCharacters))
                ?? throw new MissingMethodException("MarriageSceneNotificationItem.GetSceneNotificationCharacters");
            harmony = new Harmony(HarmonyId);
            try
            {
                harmony.Patch(characters, postfix: new HarmonyMethod(typeof(BrainrotWeddingPreview), nameof(ApplyWeddingSkins)));
                BrainrotPreviewLog.Write("Wedding cinematic appearance hook installed.");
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

        private static void ApplyWeddingSkins(SceneNotificationCharacter[] __result)
        {
            if (__result == null) return;

            for (int i = 0; i < __result.Length; i++)
            {
                SceneNotificationCharacter actor = __result[i];
                if (actor.Character?.IsHero != true || actor.OverriddenEquipment == null) continue;

                try
                {
                    if (!BrainrotHeroSkins.TryGetItem(actor.Character, out ItemObject costume)) continue;

                    // This equipment already has its ceremonial weapon slots cleared by the game.
                    Equipment visual = BrainrotPartyPreview.CreateVisualEquipment(actor.OverriddenEquipment, costume);
                    __result[i] = new SceneNotificationCharacter(actor.Character, visual, actor.OverriddenBodyProperties,
                        actor.UseCivilianEquipment, actor.CustomColor1, actor.CustomColor2, actor.UseHorse);
                }
                catch (Exception error)
                {
                    BrainrotPreviewLog.Write("Wedding appearance failed for " + actor.Character.StringId + ": " + error);
                }
            }
        }
    }
}
