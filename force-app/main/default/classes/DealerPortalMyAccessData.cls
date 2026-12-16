/**
 * DealerPortalMyAccessData
 *
 * Narrow `without sharing` read helper for DealerPortalMyAccessController.
 *
 * WHY `without sharing` IS GENUINELY REQUIRED HERE:
 *   1. Contact_Location__c, Dealer_Coverage__c and Dealer_Location__c are
 *      External-Sharing = Private and have NO sharing rules. A Partner Community
 *      user calling the main `with sharing` controller gets zero rows from those
 *      objects, even for the user's own contact/dealer. The portal must still
 *      show the user their own location, so those three reads live here.
 *   2. PermissionSetAssignment is setup metadata that a Partner Community user
 *      cannot read through with-sharing Apex. The checklist needs the running
 *      user's own assignments to report granted / not granted honestly.
 *   3. Application__c is also External-Sharing = Private; the effective scope
 *      count must apply PortalApplicationAccess.portalScopeClause (the portal
 *      rule), not the user's sharing rows.
 *
 * SECURITY: every method is scoped to ids resolved by the main controller from
 * UserInfo.getUserId() (own user -> own contact -> own dealer account). Nothing
 * here is @AuraEnabled, so the LWC cannot call it or pass another user's id.
 */
public without sharing class DealerPortalMyAccessData {

    public static List<Contact_Location__c> getContactLocations(Id contactId) {
        if (contactId == null) {
            return new List<Contact_Location__c>();
        }
        return [
            SELECT Id, Name, Is_Primary__c, Is_Active__c, Active_From__c, Active_To__c,
                   Location__r.Name, Location__r.Site_Code__c, Location__r.City__c,
                   Location__r.Province__c, Location__r.Street__c, Location__r.Postal_Code__c,
                   Location__r.Location_Status__c
            FROM Contact_Location__c
            WHERE Contact__c = :contactId
            ORDER BY Is_Primary__c DESC, Name ASC
        ];
    }

    public static List<Dealer_Coverage__c> getDealerCoverage(Id dealerAccountId) {
        if (dealerAccountId == null) {
            return new List<Dealer_Coverage__c>();
        }
        return [
            SELECT Id, Name, Coverage_Type__c, Is_Active__c, Active_From__c, Active_To__c,
                   Location__r.Name, Location__r.Site_Code__c, Location__r.City__c,
                   Location__r.Province__c
            FROM Dealer_Coverage__c
            WHERE Dealer__c = :dealerAccountId
            ORDER BY Is_Active__c DESC, Name ASC
        ];
    }

    public static Set<String> getAssignedPermissionSetNames(Id userId) {
        Set<String> names = new Set<String>();
        if (userId == null) {
            return names;
        }
        for (PermissionSetAssignment psa : [
            SELECT PermissionSet.Name
            FROM PermissionSetAssignment
            WHERE AssigneeId = :userId
        ]) {
            if (psa.PermissionSet != null && String.isNotBlank(psa.PermissionSet.Name)) {
                names.add(psa.PermissionSet.Name);
            }
        }
        return names;
    }

    /**
     * Counts Application__c records in the portal scope of the given context,
     * using the exact SOQL clause the portal list view uses
     * (PortalApplicationAccess.portalScopeClause). Internal users have no extra
     * clause and count all applications.
     */
    public static Integer countApplicationsInScope(PortalApplicationAccess.PortalContext ctx) {
        if (ctx == null) {
            return 0;
        }
        Id dealerAccountId = ctx.accountId;
        Id repContactId = ctx.contactId;
        Id meUserId = ctx.userId;
        String scope = PortalApplicationAccess.portalScopeClause(ctx);
        if (scope == null) {
            return [SELECT COUNT() FROM Application__c];
        }
        return Database.countQuery('SELECT COUNT() FROM Application__c WHERE ' + scope);
    }
}