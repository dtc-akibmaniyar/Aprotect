import { LightningElement, track } from 'lwc';
import getMyAccess from '@salesforce/apex/DealerPortalMyAccessController.getMyAccess';

export default class DealerPortalMyAccess extends LightningElement {
    @track data;
    @track isLoading = true;
    @track error;

    connectedCallback() {
        this.loadAccess();
    }

    async loadAccess() {
        this.isLoading = true;
        this.error = null;
        try {
            const result = await getMyAccess();
            this.data = result;
        } catch (err) {
            this.error = this.extractError(err);
        } finally {
            this.isLoading = false;
        }
    }

    extractError(err) {
        if (!err) {
            return 'Unknown error';
        }
        if (Array.isArray(err.body) && err.body.length > 0) {
            return err.body[0].message || err.message || 'Unknown error';
        }
        if (err.body && err.body.message) {
            return err.body.message;
        }
        return err.message || String(err);
    }

    get hasData() {
        return this.data !== undefined && this.data !== null;
    }

    get accessBannerClass() {
        if (this.data && this.data.accessDenied) {
            return 'access-banner denied';
        }
        if (this.data && !this.data.isPortalUser) {
            return 'access-banner neutral';
        }
        return 'access-banner';
    }

    get identityRows() {
        if (!this.data || !this.data.identity) {
            return [];
        }
        const i = this.data.identity;
        return [
            { label: 'User', value: i.name || '—' },
            { label: 'Contact', value: i.contactLinked ? (i.contactName || '—') : 'Not linked' },
            { label: 'Dealer', value: i.dealershipLinked ? (i.dealerName || '—') : 'Not linked' },
            { label: 'Dealer code', value: i.dealerCode || '—' },
            { label: 'Profile', value: i.profileName || '—' },
            { label: 'User type', value: i.userType || '—' },
            { label: 'Email', value: i.email || '—' },
            { label: 'Phone', value: i.phone || '—' },
            { label: 'Title', value: i.title || '—' },
            { label: 'Dealership portal access', value: i.dealershipPortalAccess || '—' }
        ];
    }

    get featureChips() {
        return this.data && this.data.features ? this.data.features : [];
    }

    get hasFeatures() {
        return this.featureChips.length > 0;
    }

    get roleRows() {
        return this.data && this.data.roles ? this.data.roles : [];
    }

    get hasRoles() {
        return this.roleRows.length > 0;
    }

    get rolesEmptyMessage() {
        if (this.data && this.data.isPortalUser) {
            return 'No role assigned — no access. Your contact has no Portal_Roles__c value.';
        }
        return 'No portal role applies to an internal user.';
    }

    get locations() {
        if (!this.data || !this.data.locations) {
            return [];
        }
        return this.data.locations.map((loc, index) => {
            const summary = [loc.siteCode, loc.city, loc.province]
                .filter(function (v) { return v; })
                .join(' · ');
            const address = [loc.street, loc.postalCode]
                .filter(function (v) { return v; })
                .join(' ');
            return {
                key: 'location-' + index,
                name: loc.name || 'Dealer location',
                summary: summary || '—',
                address: address || '',
                status: loc.status || (loc.isActive ? 'Active' : 'Inactive'),
                isPrimary: loc.isPrimary === true,
                isActive: loc.isActive === true,
                cardClass: loc.isPrimary ? 'location-card primary' : 'location-card'
            };
        });
    }

    get hasLocations() {
        return this.locations.length > 0;
    }

    get coverageRows() {
        if (!this.data || !this.data.coverage) {
            return [];
        }
        return this.data.coverage.map((cov, index) => {
            const summary = [cov.siteCode, cov.city, cov.province]
                .filter(function (v) { return v; })
                .join(' · ');
            return {
                key: 'coverage-' + index,
                coverageType: cov.coverageType || 'Coverage',
                locationName: cov.locationName || 'Location not set',
                summary: summary || '—',
                activeText: cov.isActive ? 'Active' : 'Inactive',
                badgeClass: cov.isActive ? 'cov-badge active' : 'cov-badge inactive'
            };
        });
    }

    get hasCoverage() {
        return this.coverageRows.length > 0;
    }

    get checks() {
        if (!this.data || !this.data.checks) {
            return [];
        }
        return this.data.checks.map((check) => {
            let badgeClass = 'check-badge granted';
            if (check.bypassed) {
                badgeClass = 'check-badge bypassed';
            } else if (!check.granted) {
                badgeClass = 'check-badge missing';
            }
            return {
                key: check.key,
                label: check.label,
                description: check.description,
                detail: check.detail,
                source: check.source,
                statusLabel: check.statusLabel,
                badgeClass: badgeClass
            };
        });
    }

    get scopeClass() {
        if (this.data && this.data.accessDenied) {
            return 'scope-card denied';
        }
        return 'scope-card';
    }

    get scopeNumber() {
        if (!this.data || !this.data.scope) {
            return 0;
        }
        const count = this.data.scope.visibleApplicationCount;
        return count === undefined || count === null ? 0 : count;
    }
}