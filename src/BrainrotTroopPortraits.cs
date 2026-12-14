using System;
using System.Collections.Generic;
using System.Reflection;
using HarmonyLib;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.ViewModelCollection;
using TaleWorlds.CampaignSystem.ViewModelCollection.GameMenu.Recruitment;
using TaleWorlds.Core;
using TaleWorlds.ObjectSystem;

namespace Brainrot
{
    internal static class BrainrotTroopPortraits
    {
        private const string HarmonyId = "Brainrot.TroopPortraits";
        private static readonly HashSet<string> Reported = new HashSet<string>();
        private static readonly MethodInfo RecruitmentPortraitFactory = AccessTools.DeclaredMethod(
            typeof(CampaignUIHelper), nameof(CampaignUIHelper.GetCharacterCode),
            new[] { typeof(CharacterObject), typeof(bool) });
        private static Harmony harmony;

        internal static void Install()
        {
            // The existing preview integration owns the native action-table readiness check.
            if (harmony != null || !BrainrotPartyPreview.IsInstalled) return;

            MethodInfo characterFactory = AccessTools.DeclaredMethod(typeof(CharacterCode), "CreateFrom",
                new[] { typeof(BasicCharacterObject), typeof(Equipment) })
                ?? throw new MissingMethodException("CharacterCode.CreateFrom(BasicCharacterObject, Equipment)");
            Type partyVm = AccessTools.TypeByName("TaleWorlds.CampaignSystem.ViewModelCollection.Party.PartyCharacterVM")
                ?? throw new TypeLoadException("PartyCharacterVM was not found.");
            MethodInfo partyFactory = AccessTools.DeclaredMethod(partyVm, "GetCharacterCode")
                ?? throw new MissingMethodException(partyVm.FullName, "GetCharacterCode");
            if (partyFactory.ReturnType != typeof(CharacterCode) ||
                partyFactory.GetParameters().Length != 3 ||
                !typeof(BasicCharacterObject).IsAssignableFrom(partyFactory.GetParameters()[0].ParameterType))
            {
                throw new MissingMethodException("The installed PartyCharacterVM.GetCharacterCode signature changed.");
            }

            harmony = new Harmony(HarmonyId);
            try
            {
                var postfix = new HarmonyMethod(typeof(BrainrotTroopPortraits), nameof(AfterCharacterCode));
                harmony.Patch(characterFactory, postfix: postfix);
                harmony.Patch(partyFactory, postfix: postfix);
                harmony.Patch(RecruitmentPortraitFactory,
                    postfix: new HarmonyMethod(typeof(BrainrotTroopPortraits), nameof(AfterCampaignHeroCode)));
                var recruitCard = AccessTools.DeclaredConstructor(typeof(RecruitVolunteerTroopVM), new[]
                {
                    typeof(RecruitVolunteerVM), typeof(CharacterObject), typeof(int),
                    typeof(Action<RecruitVolunteerTroopVM>), typeof(Action<RecruitVolunteerTroopVM>)
                });
                harmony.Patch(recruitCard,
                    transpiler: new HarmonyMethod(typeof(BrainrotTroopPortraits), nameof(ReplaceRecruitmentPortrait)));
                BrainrotPreviewLog.Write("Portrait hooks installed for troops, recruitment cards and campaign heroes.");
            }
            catch
            {
                Uninstall();
                throw;
            }
        }

        internal static void Uninstall()
        {
            if (harmony == null) return;
            harmony.UnpatchAll(HarmonyId);
            harmony = null;
        }

        private static IEnumerable<CodeInstruction> ReplaceRecruitmentPortrait(IEnumerable<CodeInstruction> instructions)
        {
            return instructions.MethodReplacer(RecruitmentPortraitFactory,
                AccessTools.DeclaredMethod(typeof(BrainrotTroopPortraits), nameof(CreateRecruitmentPortrait)));
        }

        private static CharacterCode CreateRecruitmentPortrait(CharacterObject character, bool useCivilian)
        {
            CharacterCode code = CampaignUIHelper.GetCharacterCode(character, useCivilian);
            if (character?.IsHero == false)
                AfterCharacterCode(character, RecruitmentPortraitFactory, ref code);
            return code;
        }

        private static void AfterCampaignHeroCode(CharacterObject character, MethodBase __originalMethod,
            ref CharacterCode __result)
        {
            if (character?.IsHero == true)
                AfterCharacterCode(character, __originalMethod, ref __result);
        }

        private static void AfterCharacterCode([HarmonyArgument(0)] BasicCharacterObject character,
            MethodBase __originalMethod, ref CharacterCode __result)
        {
            // Keep hidden placeholders empty and replace only the transient image description.
            if (character == null || __result == null || __result.IsEmpty) return;

            try
            {
                ItemObject item;
                string itemId;
                if (character.IsHero)
                {
                    if (!BrainrotHeroSkins.TryGetItem(character, out item)) return;
                    itemId = item.StringId;
                }
                else
                {
                    bool rosterTroop = __originalMethod.DeclaringType != typeof(CharacterCode);
                    if (!BrainrotPartyPreview.TryGetTroopReplacement(character, out itemId, rosterTroop)) return;
                    item = MBObjectManager.Instance.GetObject<ItemObject>(itemId);
                }
                if (item == null || item.ArmorComponent == null || string.IsNullOrWhiteSpace(item.MultiMeshName))
                {
                    ReportOnce("Portrait item unavailable: troop=" + character.StringId + "; item=" + itemId);
                    return;
                }
                if (!BrainrotPartyPreview.TryProbeMesh(item, out string meshDiagnostic))
                {
                    ReportOnce("Leaving native portrait intact: troop=" + character.StringId + "; " + meshDiagnostic);
                    return;
                }

                CharacterCode nativeCode = __result;
                Equipment source = nativeCode.CalculateEquipment();
                if (source == null) return;
                Equipment visual = BrainrotPartyPreview.CreateVisualEquipment(source, item);
                CharacterCode replacement = CreatePortraitCode(nativeCode, visual);
                __result = replacement;

                string origin = __originalMethod.DeclaringType.Name + "." + __originalMethod.Name;
                string diagnosticKey = origin + ":" + character.StringId;
                if (Reported.Add(diagnosticKey))
                {
                    BrainrotPreviewLog.Write("Portrait data prepared: source=" + origin +
                        "; troop=" + character.StringId + "; body=" + itemId + "; " + meshDiagnostic +
                        "; cache-key-changed=" + (nativeCode.Code != replacement.Code));
                }
            }
            catch (Exception exception)
            {
                ReportOnce("Portrait replacement failed for " + character.StringId + ": " + exception);
            }
        }

        internal static CharacterCode CreatePortraitCode(CharacterCode nativeCode, Equipment visual)
        {
            if (nativeCode == null) throw new ArgumentNullException(nameof(nativeCode));
            if (visual == null) throw new ArgumentNullException(nameof(visual));

            // A new code changes both ImageIdentifier.Id and the thumbnail RenderId before
            // the native cache is queried. No cached vanilla image needs to be overwritten.
            return CharacterCode.CreateFrom(visual.CalculateEquipmentCode(), nativeCode.BodyProperties,
                nativeCode.IsFemale, nativeCode.IsHero, nativeCode.Color1, nativeCode.Color2,
                nativeCode.FormationClass, nativeCode.Race);
        }

        private static void ReportOnce(string message)
        {
            if (Reported.Add(message)) BrainrotPreviewLog.Write(message);
        }
    }
}
