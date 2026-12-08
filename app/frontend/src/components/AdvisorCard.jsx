import React from 'react';
import { Phone, Mail, Globe, MapPin, Building2, UserCheck } from 'lucide-react';

export default function AdvisorCard() {
  return (
    <div className="mt-3 mb-2 bg-card border border-personal/20 rounded-xl overflow-hidden shadow-sm w-full block">
      <div className="bg-personal/5 px-4 py-3 border-b border-personal/10 flex items-center gap-3">
        <div className="bg-personal p-2 rounded-lg text-primary-foreground">
          <Building2 className="w-5 h-5" />
        </div>
        <div>
          <h4 className="font-display font-bold text-personal text-sm leading-tight">Ghanchi Investments</h4>
          <p className="text-[11px] text-muted-foreground flex items-center gap-1 mt-0.5 font-medium">
            <UserCheck className="w-3 h-3" />
            Chandrakant B. Ghanchi · 16+ years
          </p>
        </div>
        <span className="ml-auto self-start text-[10px] uppercase tracking-wider font-semibold text-personal bg-personal/10 rounded-full px-2 py-0.5">
          Ledger partner
        </span>
      </div>
      
      <div className="p-3 space-y-1 bg-card">
        <a href="tel:+919820926446" className="flex items-start gap-3 text-sm hover:bg-muted/50 p-2 rounded-lg transition-colors group cursor-pointer decoration-transparent">
          <Phone className="w-4 h-4 text-muted-foreground mt-0.5 group-hover:text-personal" />
          <div>
            <span className="block font-semibold text-foreground group-hover:text-personal">+91 9820926446</span>
            <span className="block text-[10px] uppercase tracking-wider text-muted-foreground mt-0.5">Click to call</span>
          </div>
        </a>

        <a href="mailto:chandrakantlic@gmail.com" className="flex items-start gap-3 text-sm hover:bg-muted/50 p-2 rounded-lg transition-colors group cursor-pointer decoration-transparent">
          <Mail className="w-4 h-4 text-muted-foreground mt-0.5 group-hover:text-personal" />
          <div>
            <span className="block font-semibold text-foreground group-hover:text-personal">chandrakantlic@gmail.com</span>
            <span className="block text-[10px] uppercase tracking-wider text-muted-foreground mt-0.5">Click to email</span>
          </div>
        </a>

        <a href="https://www.ghanchiinvest.com" target="_blank" rel="noopener noreferrer" className="flex items-start gap-3 text-sm hover:bg-muted/50 p-2 rounded-lg transition-colors group cursor-pointer decoration-transparent">
          <Globe className="w-4 h-4 text-muted-foreground mt-0.5 group-hover:text-personal" />
          <div>
            <span className="block font-semibold text-foreground group-hover:text-personal">www.ghanchiinvest.com</span>
            <span className="block text-[10px] uppercase tracking-wider text-muted-foreground mt-0.5">Visit website</span>
          </div>
        </a>

        <a href="https://maps.google.com/?q=Ghanchi+Investments+CBD+Belapur" target="_blank" rel="noopener noreferrer" className="flex items-start gap-3 text-sm hover:bg-muted/50 p-2 rounded-lg transition-colors group cursor-pointer decoration-transparent">
          <MapPin className="w-4 h-4 text-muted-foreground mt-0.5 group-hover:text-personal shrink-0" />
          <div>
            <span className="block font-semibold text-foreground group-hover:text-personal leading-snug">Shop No. 27, Sector 11, CBD Belapur, Navi Mumbai</span>
            <span className="block text-[10px] uppercase tracking-wider text-muted-foreground mt-1">Get directions</span>
          </div>
        </a>
      </div>
    </div>
  );
}
