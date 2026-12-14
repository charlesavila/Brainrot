using System;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using System.Reflection.Emit;
using System.Runtime.CompilerServices;
using HarmonyLib;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.Party;
using TaleWorlds.Core;
using TaleWorlds.MountAndBlade;
using TaleWorlds.MountAndBlade.View;

namespace Brainrot
{
    internal static class BrainrotCampaignMapVisuals
    {
        private const string HarmonyId = "Brainrot.CampaignMapVisuals";
        private static Harmony harmony;
        private static PropertyInfo iconMountVisuals;
        private static readonly ConditionalWeakTable<object, AgentVisuals> HiddenIconMounts =
            new ConditionalWeakTable<object, AgentVisuals>();

        internal static void Install()
        {
            if (harmony != null || !BrainrotPartyPreview.IsInstalled) return;

            Type tableau = AccessTools.TypeByName("SandBox.View.Map.MapConversationTableau")
                ?? throw new TypeLoadException("MapConversationTableau was not found.");
            MethodInfo spawnLeader = AccessTools.DeclaredMethod(tableau, "SpawnOpponentLeader", Type.EmptyTypes)
                ?? throw new MissingMethodException(tableau.FullName, "SpawnOpponentLeader");
            MethodInfo spawnBodyguard = AccessTools.DeclaredMethod(tableau, "SpawnOpponentBodyguardCharacter",
                new[] { typeof(CharacterObject), typeof(int), typeof(PartyBase) })
                ?? throw new MissingMethodException(tableau.FullName, "SpawnOpponentBodyguardCharacter");
            Type partyVisuals = AccessTools.TypeByName("SandBox.View.SandBoxViewHelpers+MobilePartyVisualHelper")
                ?? throw new TypeLoadException("MobilePartyVisualHelper was not found.");
            MethodInfo createRider = AccessTools.DeclaredMethod(partyVisuals, "GetHumanAgentPartyVisual")
                ?? throw new MissingMethodException(partyVisuals.FullName, "GetHumanAgentPartyVisual");
            Type partyIcon = AccessTools.TypeByName("SandBox.View.Map.Visuals.MobilePartyVisual")
                ?? throw new TypeLoadException("MobilePartyVisual was not found.");
            iconMountVisuals = AccessTools.DeclaredProperty(partyIcon, "MountAgentVisuals")
                ?? throw new MissingMemberException(partyIcon.FullName, "MountAgentVisuals");
            harmony = new Harmony(HarmonyId);
            try
            {
                var transpiler = new HarmonyMethod(typeof(BrainrotCampaignMapVisuals), nameof(AddLeaderCostume));
                harmony.Patch(spawnLeader, transpiler: transpiler);
                harmony.Patch(createRider, transpiler: transpiler);
                harmony.Patch(spawnBodyguard, transpiler: new HarmonyMethod(
                    typeof(BrainrotCampaignMapVisuals), nameof(AddBodyguardCostume)));
                harmony.Patch(AccessTools.DeclaredMethod(partyIcon, "AddCharacterToPartyIcon"),
                    postfix: new HarmonyMethod(typeof(BrainrotCampaignMapVisuals), nameof(HidePartyIconMount)));
                var keepMountHidden = new HarmonyMethod(typeof(BrainrotCampaignMapVisuals), nameof(KeepPartyIconMountHidden));
                harmony.Patch(AccessTools.DeclaredMethod(partyIcon, "OnStartup"), postfix: keepMountHidden);
                harmony.Patch(AccessTools.DeclaredMethod(partyIcon, "TickFadingState"), postfix: keepMountHidden);
                BrainrotPreviewLog.Write("Campaign map party and conversation appearance hooks installed.");
            }
            catch
            {
                Uninstall();
                throw;
            }
        }

        private static void HidePartyIconMount(object __instance, [HarmonyArgument(1)] CharacterObject rider)
        {
            HiddenIconMounts.Remove(__instance);
            if (!BrainrotHiddenMount.AppliesTo(rider) ||
                !(iconMountVisuals.GetValue(__instance) is AgentVisuals mount)) return;

            mount.SetVisible(false);
            HiddenIconMounts.Add(__instance, mount);
        }

        private static void KeepPartyIconMountHidden(object __instance)
        {
            if (!HiddenIconMounts.TryGetValue(__instance, out AgentVisuals mount)) return;
            if (ReferenceEquals(iconMountVisuals.GetValue(__instance), mount)) mount.SetVisible(false);
            else HiddenIconMounts.Remove(__instance);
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

        private static IEnumerable<CodeInstruction> AddBodyguardCostume(IEnumerable<CodeInstruction> instructions)
        {
            var result = instructions.ToList();
            MethodInfo setEquipment = AccessTools.DeclaredMethod(typeof(AgentVisualsData),
                nameof(AgentVisualsData.Equipment), new[] { typeof(Equipment) });
            int index = result.FindIndex(instruction => instruction.Calls(setEquipment));
            if (index < 0 || result.Count(instruction => instruction.Calls(setEquipment)) != 1)
                throw new MissingMethodException("The map conversation bodyguard equipment pattern changed.");

            var loadCharacter = new CodeInstruction(OpCodes.Ldarg_1);
            result[index].MoveLabelsTo(loadCharacter);
            result.InsertRange(index, new[]
            {
                loadCharacter,
                new CodeInstruction(OpCodes.Ldc_I4_0),
                new CodeInstruction(OpCodes.Call, AccessTools.DeclaredMethod(
                    typeof(BrainrotCampaignMapVisuals), nameof(GetLeaderVisualEquipment)))
            });
            return result;
        }

        private static Equipment GetLeaderVisualEquipment(Equipment equipment, CharacterObject leader, bool conversation)
        {
            try
            {
                if (equipment == null || leader == null) return equipment;

                ItemObject costume;
                if (leader.IsHero)
                {
                    if (!BrainrotHeroSkins.TryGetItem(leader, out costume)) return equipment;
                }
                else if (!BrainrotPartyPreview.TryGetTroopReplacement(leader, out string itemId,
                    rosterTroop: !conversation) || !BrainrotHeroSkins.TryGetCostume(itemId, out costume))
                    return equipment;

                Equipment visual = BrainrotPartyPreview.CreateVisualEquipment(equipment, costume);
                if (conversation)
                    BrainrotPreviewLog.Write("Map conversation appearance built: character=" + leader.StringId +
                        "; body=" + costume.StringId);
                return visual;
            }
            catch (Exception error)
            {
                BrainrotPreviewLog.Write("Campaign map appearance lookup failed: " + error);
            }
            return equipment;
        }
    }
}
