using System;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using System.Reflection.Emit;
using HarmonyLib;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.Core;

namespace Brainrot
{
    internal static class BrainrotCampaignMapVisuals
    {
        private const string HarmonyId = "Brainrot.CampaignMapVisuals";
        private static Harmony harmony;

        internal static void Install()
        {
            if (harmony != null || !BrainrotPartyPreview.IsInstalled) return;

            Type tableau = AccessTools.TypeByName("SandBox.View.Map.MapConversationTableau")
                ?? throw new TypeLoadException("MapConversationTableau was not found.");
            MethodInfo spawnLeader = AccessTools.DeclaredMethod(tableau, "SpawnOpponentLeader", Type.EmptyTypes)
                ?? throw new MissingMethodException(tableau.FullName, "SpawnOpponentLeader");
            Type partyVisuals = AccessTools.TypeByName("SandBox.View.SandBoxViewHelpers+MobilePartyVisualHelper")
                ?? throw new TypeLoadException("MobilePartyVisualHelper was not found.");
            MethodInfo createRider = AccessTools.DeclaredMethod(partyVisuals, "GetHumanAgentPartyVisual")
                ?? throw new MissingMethodException(partyVisuals.FullName, "GetHumanAgentPartyVisual");
            harmony = new Harmony(HarmonyId);
            try
            {
                var transpiler = new HarmonyMethod(typeof(BrainrotCampaignMapVisuals), nameof(AddLeaderCostume));
                harmony.Patch(spawnLeader, transpiler: transpiler);
                harmony.Patch(createRider, transpiler: transpiler);
                BrainrotPreviewLog.Write("Campaign map party and conversation appearance hooks installed.");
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

        internal static void RefreshChangedParties(IReadOnlyDictionary<string, string> previous,
            IReadOnlyDictionary<string, string> current)
        {
            if (harmony == null || Campaign.Current == null) return;
            try
            {
                foreach (string heroId in previous.Keys.Union(current.Keys))
                {
                    previous.TryGetValue(heroId, out string oldChoice);
                    current.TryGetValue(heroId, out string newChoice);
                    if (oldChoice == newChoice) continue;

                    Hero hero = Hero.Find(heroId);
                    MobileParty party = hero?.PartyBelongedTo;
                    if (party != null && party.LeaderHero == hero) party.Party.SetVisualAsDirty();
                }
            }
            catch (Exception error)
            {
                BrainrotPreviewLog.Write("Campaign map party appearance refresh failed: " + error);
            }
        }

        private static IEnumerable<CodeInstruction> AddLeaderCostume(IEnumerable<CodeInstruction> instructions,
            MethodBase original)
        {
            var result = instructions.ToList();
            MethodInfo cloneEquipment = AccessTools.DeclaredMethod(typeof(Equipment), nameof(Equipment.Clone),
                new[] { typeof(bool) });
            int cloneIndex = result.FindIndex(instruction => instruction.Calls(cloneEquipment));
            LocalVariableInfo[] characters = original.GetMethodBody().LocalVariables
                .Where(local => local.LocalType == typeof(CharacterObject)).ToArray();
            if (cloneIndex < 0 || result.Count(instruction => instruction.Calls(cloneEquipment)) != 1 ||
                characters.Length != 1)
            {
                throw new MissingMethodException("The campaign map leader equipment pattern changed in " + original.Name + ".");
            }

            // Both paths use this copy for the human model. The conversation also caches its equipment code.
            result.InsertRange(cloneIndex + 1, new[]
            {
                CodeInstruction.LoadLocal(characters[0].LocalIndex),
                new CodeInstruction(original.Name == "SpawnOpponentLeader" ? OpCodes.Ldc_I4_1 : OpCodes.Ldc_I4_0),
                new CodeInstruction(OpCodes.Call, AccessTools.DeclaredMethod(
                    typeof(BrainrotCampaignMapVisuals), nameof(GetLeaderVisualEquipment)))
            });
            return result;
        }

        private static Equipment GetLeaderVisualEquipment(Equipment equipment, CharacterObject leader, bool conversation)
        {
            try
            {
                if (equipment != null && BrainrotHeroSkins.TryGetItem(leader, out ItemObject costume))
                {
                    Equipment visual = BrainrotPartyPreview.CreateVisualEquipment(equipment, costume);
                    if (conversation)
                        BrainrotPreviewLog.Write("Map conversation appearance built: character=" + leader.StringId +
                            "; body=" + costume.StringId);
                    return visual;
                }
            }
            catch (Exception error)
            {
                BrainrotPreviewLog.Write("Campaign map appearance lookup failed: " + error);
            }
            return equipment;
        }
    }
}
