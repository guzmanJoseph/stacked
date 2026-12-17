import {today} from '../utils/calc';
import { useState, useEffect, useCallback } from 'react';
import { supabase } from '../supabaseClient';

const emptyData = {
  poker: [],
};

export function useData(user) {
  const [storedData, setData] = useState(emptyData);
  const [dataOwner, setDataOwner] = useState(null);
  const userId = user?.id;
  const data = dataOwner === userId ? storedData : emptyData;

  useEffect(() => {
    let active = true;
    setData(emptyData);
    setDataOwner(null);
    async function loadUserData() {
      if (!userId) return;

      const poker=[];
      for(let offset=0;active;offset+=500){
        const {data:rows,error}=await supabase.from('poker_sessions')
          .select('*').eq('user_id',userId)
          .order('created_at',{ascending:false}).order('id',{ascending:false}).range(offset,offset+499);
        if(error){console.error('Poker load error:',error);return}
        poker.push(...rows);
        if(rows.length<500)break;
      }

      if (active) {
        setData({ poker: poker || [] });
        setDataOwner(userId);
      }
    }

    loadUserData();
    return () => { active = false; };
  }, [userId]);

  const addPoker = useCallback(
    async ({ opp, buyin, cashout, hours, date, group_id, location, play_mode }) => {
      if (!user) return;

      const pnl = Number(cashout) - Number(buyin);

      const newSession = {
        user_id: user.id,
        opp, location,
        ...(play_mode ? { play_mode } : {}),
        buyin: Number(buyin),
        cashout: Number(cashout),
        hours: hours ? Number(hours) : 0,
        date,
        group_id: group_id || null,
        pnl,
      };

      const { data: inserted, error } = await supabase
        .from('poker_sessions')
        .insert(newSession)
        .select()
        .single();

      if (error) {
        alert(error.message);
        return;
      }

      setData((prev) => ({
        ...prev,
        poker: [inserted, ...prev.poker],
      }));
      return inserted;
    },
    [user]
  );

  const deletePoker = useCallback(async (id) => {
    const { error } = await supabase
      .from('poker_sessions')
      .delete()
      .eq('id', id);

    if (error) {
      alert(error.message);
      return;
    }

    setData((prev) => ({
      ...prev,
      poker: prev.poker.filter((p) => p.id !== id),
    }));
  }, []);

  const editPoker = useCallback(async (id, updates) => {
    const pnl = Number(updates.cashout) - Number(updates.buyin);

    const { data: updated, error } = await supabase
      .from('poker_sessions')
      .update({
        ...updates,
        buyin: Number(updates.buyin),
        cashout: Number(updates.cashout),
        hours: updates.hours ? Number(updates.hours) : 0,
        group_id: updates.group_id || null,
        pnl,
      })
      .eq('id', id)
      .select()
      .single();

    if (error) {
      alert(error.message);
      return;
    }

    setData((prev) => ({
      ...prev,
      poker: prev.poker.map((p) => (p.id === id ? updated : p)),
    }));
    return updated;
  }, []);

  const stats = useCallback(() => {
    const total = data.poker.reduce((a, p) => a + Number(p.pnl || 0), 0);

    const monthStr = today().slice(0, 7);

    const monthTotal = data.poker
      .filter((p) => p.date?.startsWith(monthStr))
      .reduce((a, p) => a + Number(p.pnl || 0), 0);

    const winningSessions = data.poker.filter((p) => Number(p.pnl || 0) > 0)
      .length;

    const winPct = data.poker.length
      ? Math.round((winningSessions / data.poker.length) * 100)
      : 0;

    return {
      total,
      monthTotal,
      winPct,
      pokerPnl: total,
    };
  }, [data]);

  return {
    data,
    addPoker,
    deletePoker,
    editPoker,
    stats,
  };
}